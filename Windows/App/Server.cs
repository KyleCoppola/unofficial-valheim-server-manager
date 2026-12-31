using System.Windows.Threading;

namespace UVSM;

internal sealed class Server(LocalData data)
{
    public string Root => data.Root;
    public readonly WorldStore Store = new(data.Root);
    public Profile? Profile { get; private set; } = data.Load();
    public Session Session { get; private set; } = new();
    public readonly Queue<string> Log = [];
    public bool Busy { get; private set; }
    public bool Running => child != null;
    public bool Stopped => !Busy && !Running;
    public string Status => Busy ? operation : !Running ? "Stopped" : stopRequested ? "Waiting for shutdown" :
        Session.Ready ? "Running in background" : Session.Connected ? "Waiting for world readiness" : "Starting";
    public string Notice { get; private set; } = "";
    public string Limit => Profile?.Plan.Limit == false ? "Idle limiter off" : lease?.State ?? "Not running";
    public string Memory { get; private set; } = "—";
    public string Next { get; private set; } = "No scheduled task while stopped.";
    public event Action? Changed, Joined, HistoryChanged;
    public event Action<string>? Warn;
    public event Action<string>? Output;
    public readonly Dispatcher UI = Dispatcher.CurrentDispatcher;
    Process? child;
    string operation = "";
    CpuLease? lease;
    Planner? planner;
    bool aboveBudget, stopRequested;
    long lastRestart;
    int retries;

    public static void NoOtherServer()
    {
        static bool Active(string name)
        {
            var all = Process.GetProcessesByName(name);
            foreach (var p in all) p.Dispose();
            return all.Length != 0;
        }
        if (Active("valheim_server")) throw new UserError("Another Valheim server is running. Stop it safely before managing files or starting a server here.");
        if (Active("steamcmd")) throw new UserError("SteamCMD is already running. Wait for it to finish before continuing.");
    }
    public void RequireStopped()
    {
        if (!Stopped) throw new UserError("Stop the server and wait until shutdown and file operations finish.");
        NoOtherServer();
        data.Unchanged();
        Store.Ready();
    }
    public void Save(Profile p)
    {
        if (Running && (p.World != Profile!.World || p.Server != Profile.Server || p.Steam != Profile.Steam ||
            p.Preset != Profile.Preset || !p.Keys.OrderBy(k => k.Key).SequenceEqual(Profile.Keys.OrderBy(k => k.Key)) ||
            !p.Modifiers.OrderBy(k => k.Key).SequenceEqual(Profile.Modifiers.OrderBy(k => k.Key))))
            throw new UserError("Stop the server before changing world keys or installation paths.");
        data.Save(p);
        Profile = p;
        planner?.Change(p.Plan, DateTime.Now);
        if (!p.Plan.Limit) lease?.Release();
        Changed?.Invoke();
    }
    public void Say(string s)
    {
        Notice = s;
        Append(s);
        Changed?.Invoke();
    }
    void Append(string line)
    {
        if (Log.Count >= 500) Log.Dequeue();
        Log.Enqueue(line);
        Output?.Invoke(line);
    }
    public static string Explain(Exception e) => e is UserError ? e.Message :
        e is UnauthorizedAccessException ? "Access denied. Choose a writable local directory under your own account." :
        e is IOException ? "A file is missing, busy or inaccessible. Check folders and disk space. All recovery copies were retained." :
        "The operation could not finish. Check the installation and saved configuration. Preserve backups and retry.";
    public async Task Run(string title, Func<Task> work)
    {
        if (Busy) { Say("Wait for the current operation to finish."); return; }
        if (Running && stopRequested && title != "Stopping") { Say("Shutdown pending. Check the server console."); return; }
        Busy = true; operation = title;
        lease?.Release();
        Changed?.Invoke();
        try { await work(); }
        catch (Exception e) { Say(Explain(e)); Warn?.Invoke(Notice); }
        finally
        {
            Busy = false;
            Changed?.Invoke();
        }
    }

    public async Task<string> Install(string steam, string? existing = null)
    {
        NoOtherServer();
        data.Unchanged();
        Store.Ready();
        Safety.Program(steam, "steamcmd.exe");
        var dest = existing ?? Safety.Folder(Path.Combine(Root, "installations", Guid.NewGuid().ToString("N")));
        var exe = Path.Combine(dest, "valheim_server.exe");
        CheckTarget(dest, steam);
        await Task.Run(() => CheckTree(dest));
        data.Unchanged();
        Store.Ready();
        NoOtherServer();
        CheckTarget(dest, steam);
        if (existing != null) Safety.Program(exe, "valheim_server.exe");
        else if (Directory.EnumerateFileSystemEntries(dest).Any()) throw new UserError("The fresh installation directory is no longer empty.");
        using var process = WindowsHost.Create(steam, UVSM.Profile.InstallArgs(dest));
        process.StartInfo.CreateNoWindow = true;
        int confirmed = 0, missingConfig = 0;
        void Line(object sender, DataReceivedEventArgs e)
        {
            if (e.Data is not string raw) return;
            if (UVSM.Profile.Installed(raw)) Interlocked.Exchange(ref confirmed, 1);
            if (UVSM.Profile.MissingInstallConfiguration(raw)) Interlocked.Exchange(ref missingConfig, 1);
            var line = UVSM.Session.Filter(raw, "");
            UI.InvokeAsync(() => Append(line), DispatcherPriority.Background);
        }
        process.OutputDataReceived += Line;
        process.ErrorDataReceived += Line;
        process.Start();
        process.StandardInput.Close();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        await process.WaitForExitAsync();
        if (missingConfig != 0)
            throw new UserError(existing == null
                ? "SteamCMD reported missing configuration. This can happen on its first update. Choose Install server again to try a new folder. Partial files were kept."
                : "SteamCMD reported missing configuration. The server remains stopped. Review Console and verify the installation before retrying.");
        if (process.ExitCode != 0 || confirmed != 1)
            throw new UserError("SteamCMD did not confirm success. Check the console and available disk space. Partial files remain in " + dest);
        CheckTarget(dest, steam);
        await Task.Run(() => CheckTree(dest));
        Safety.Program(exe, "valheim_server.exe");
        return exe;
    }
    internal void CheckTarget(string folder, string steam)
    {
        Safety.Program(steam, "steamcmd.exe");
        var dest = WindowsHost.FullFolder(folder);
        var tool = WindowsHost.FullFolder(Path.GetDirectoryName(steam)!);
        var root = WindowsHost.FullFolder(Root);
        var app = WindowsHost.FullFolder(AppContext.BaseDirectory);
        static bool Under(string a, string b) => a.Equals(b, StringComparison.OrdinalIgnoreCase) ||
            a.StartsWith(b + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
        static bool Overlaps(string a, string b) => Under(a, b) || Under(b, a);
        var managed = string.Equals(Path.GetDirectoryName(dest), Path.Combine(root, "installations"), StringComparison.OrdinalIgnoreCase)
            && Guid.TryParseExact(Path.GetFileName(dest), "N", out _);
        if ((!managed && Overlaps(dest, root)) || Overlaps(tool, root) ||
            Overlaps(dest, app) || Overlaps(tool, app) || Overlaps(tool, dest))
            throw new UserError("Use separate, non-overlapping folders for the server, SteamCMD, UVSM and your local data.");
    }
    internal static void CheckTree(string folder)
    {
        Safety.Local(folder);
        var pending = new Stack<string>();
        pending.Push(folder);
        while (pending.TryPop(out var current))
        {
            foreach (var child in Directory.EnumerateFileSystemEntries(current))
            {
                Safety.Local(child);
                if (Directory.Exists(child)) pending.Push(child);
                else if (current != folder && Path.GetFileName(child).Equals("valheim_server.exe", StringComparison.OrdinalIgnoreCase))
                    throw new UserError("Another installation is nested inside the selected folder. Separate the installations first.");
            }
        }
    }
    public void Start()
    {
        if (Running) throw new UserError("This server is already running.");
        NoOtherServer();
        data.Unchanged();
        Store.Ready();
        var p = Profile!;
        Safety.Program(p.Server, "valheim_server.exe");
        Safety.Local(Store.Saves); Safety.Local(Store.Live);
        if (World.Exists(Store.Live, p.World)) World.Inspect(Store.Live, p.World);
        var secret = LocalData.Unlock(p);
        var process = WindowsHost.Create(p.Server, p.Launch(secret, Store.Saves));
        Session = new();
        void Line(object sender, DataReceivedEventArgs e)
        {
            if (e.Data is not string raw) return;
            var line = UVSM.Session.Filter(raw, secret);
            UI.InvokeAsync(() =>
            {
                if (child != process) return;
                var joins = Session.Joins;
                var now = Environment.TickCount64;
                Session.Read(line, now);
                if (!Session.CanLimit(now)) lease?.Release();
                if (Session.Joins > joins && Profile!.JoinSound) Joined?.Invoke();
                Append(line);
            }, DispatcherPriority.Normal);
        }
        process.OutputDataReceived += Line;
        process.ErrorDataReceived += Line;
        WindowsHost.StartServer(process);
        stopRequested = false;
        child = process;
        lastRestart = Environment.TickCount64;
        planner ??= new Planner(p.Plan, DateTime.Now);
        planner.Restarted(DateTime.Now);
        WindowsHost.StayAwake(true);
        process.StandardInput.Close();
        process.BeginOutputReadLine(); process.BeginErrorReadLine();
        if (!child.HasExited) lease = new CpuLease(child);
        Say("Waiting for the server to register. Check Console for progress.");
    }
    void Clear(bool final)
    {
        lease?.Dispose(); lease = null;
        child?.Dispose(); child = null;
        WindowsHost.StayAwake(false);
        Session = new(); Memory = "—"; Next = "No scheduled task while stopped.";
        if (final) { planner = null; retries = 0; }
    }
    async Task Stop(bool final)
    {
        if (child == null) return;
        lease?.Release();
        stopRequested = true;
        WindowsHost.Interrupt(child);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(120));
        try { await child.WaitForExitAsync(timeout.Token); }
        catch (OperationCanceledException)
        {
            throw new UserError("Shutdown has not finished. No forced termination or update. Check the dedicated server console.");
        }
        if (child.ExitCode != 0)
        {
            Clear(true);
            throw new UserError("The server returned a nonzero exit code. Check saves and backups before restarting. Maintenance cancelled.");
        }
        Clear(final);
        Say("Server stopped.");
    }
    public Task Toggle()
    {
        retries = 0;
        return Running ? Run("Stopping", () => Stop(true)) : Run("Starting", () => { Start(); return Task.CompletedTask; });
    }
    public Task Backup() => Run("Backing up", async () =>
    {
        var p = Profile!;
        if (!Running) NoOtherServer();
        var saved = await Task.Run(() => Store.Backup(p.World, p.Plan.Keep));
        planner?.BackedUp(DateTime.Now);
        Say(saved == null ? "World unchanged. A verified copy already exists." : "Snapshot verified and saved.");
        HistoryChanged?.Invoke();
    });
    public Task Maintenance(bool update) => Run(update ? "Updating" : "Restarting", async () =>
    {
        data.Unchanged();
        var p = Profile!;
        if (update) { Safety.Program(p.Steam, "steamcmd.exe"); Safety.Program(p.Server, "valheim_server.exe"); }
        var resume = Running;
        if (update) CheckTarget(Path.GetDirectoryName(p.Server)!, p.Steam);
        await Stop(false);
        try
        {
            NoOtherServer();
            data.Unchanged();
            Store.Ready();
            if (update)
            {
                if (World.Exists(Store.Live, p.World))
                {
                    await Task.Run(() => Store.Backup(p.World, p.Plan.Keep, "pre-update"));
                    HistoryChanged?.Invoke();
                }
                await Install(p.Steam, Path.GetDirectoryName(p.Server));
                planner?.Updated(DateTime.Now);
                Say("Server update complete.");
            }
            if (resume) Start();
        }
        catch { if (!Running) planner = null; throw; }
    });

    public async Task Tick()
    {
        if (child == null) return;
        var now = Environment.TickCount64;
        if (child.HasExited)
        {
            if (Busy) return;
            var failed = !stopRequested && child.ExitCode != 0;
            Clear(!failed);
            if (failed && retries++ < 2)
            {
                await Run("Restarting after unexpected exit", async () =>
                {
                    Say("Unexpected exit. Retrying in 20 seconds.");
                    await Task.Delay(20000);
                    Start();
                });
            }
            else { planner = null; Say(failed ? "Repeated unexpected exits. Check the server console before retrying." : "Server exited."); }
            return;
        }
        if (stopRequested) { lease?.Release(); return; }
        if (now - lastRestart > 300000) retries = 0;
        Session.Tick(now);
        lease?.Tick(!Busy && Profile!.Plan.Limit && Session.CanLimit(now));
        if (Busy) return;
        child.Refresh();
        if (child.HasExited) return;
        using var self = Process.GetCurrentProcess();
        var mb = child.WorkingSet64 / 1048576;
        Memory = mb.ToString("N0") + " MB";
        var high = mb + self.WorkingSet64 / 1048576 >= Profile!.Plan.MemoryMB;
        if (high && !aboveBudget) Warn?.Invoke("Combined server and manager memory exceeds your warning threshold.");
        aboveBudget = high;
        var empty = Session.Empty(now);
        var next = planner!.Next(empty);
        var time = DateTime.Now;
        Next = $"Next {next.Kind.ToString().ToLowerInvariant()} · {next.Due:g}";
        if (Notice.StartsWith("Waiting for"))
            Notice = Session.Ready ? "World loaded and server registered." :
                Session.Connected ? "Waiting for the world to finish loading. Check Console for progress." : Notice;
        Changed?.Invoke();
        // The Steam connection can precede world loading and registration by many seconds.
        if (!Session.Ready) return;
        if (planner.Warning(next, time, empty) is int n)
        {
            Say($"Scheduled {next.Kind.ToString().ToLowerInvariant()} in {n} minutes. Players will disconnect.");
            Warn?.Invoke(Notice);
        }
        if (next.Due > time) return;
        switch (next.Kind)
        {
            case TaskKind.Backup: planner.BackedUp(time); await Backup(); break;
            case TaskKind.Update: planner.Updated(time); await Maintenance(true); break;
            case TaskKind.Restart: planner.Restarted(time); await Maintenance(false); break;
        }
    }
}
