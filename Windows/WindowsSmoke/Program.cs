using System.Diagnostics;
using System.IO;
using System.Windows;
using UVSM;

// Run on a disposable Windows desktop. Never opens an installation, world or UVSM profile.
internal static class Smoke
{
    static void Verify(bool ok, string step)
    {
        if (!ok) throw new Exception("Failed " + step);
    }
    static void Refused(Action action)
    {
        try { action(); }
        catch (UserError) { return; }
        throw new Exception("Expected refusal");
    }
    static void CheckLocalFiles()
    {
        var dir = Safety.Folder(Path.Combine(Path.GetTempPath(), "UVSM-smoke-" + Guid.NewGuid().ToString("N")));
        try
        {
            string Folder(params string[] names) => Safety.Folder(Path.Combine([dir, .. names]));
            var data = new LocalData(Folder("profile"));
            var manager = new Server(data);
            Verify(manager.Profile == null, "empty profile");
            var a = LocalData.Digest(["first fixture"]);
            var b = LocalData.Digest(["other fixture"]);
            data.Accept(a);
            var other = new LocalData(data.Root);
            Verify(other.Accepted(a) && !other.Accepted(b), "synthetic receipt");
            var secret = Guid.NewGuid().ToString("N");
            var profile = new Profile { Name = "Sample", World = "Pine", ProtectedJoin = LocalData.Protect(secret) };
            manager.Save(profile);
            var config = Path.Combine(data.Root, "profile.json");
            Verify(!File.ReadAllText(config).Contains(secret) && LocalData.Unlock(other.Load()!) == secret, "DPAPI file");
            other.Save(profile with { Port = 2460 });
            Refused(() => manager.Save(profile));
            File.WriteAllText(config, "{");
            Refused(() => other.Load());
            // Inert stand-ins for folder validation only. Never launch these files.
            var toolFolder = Folder("tool");
            var tool = Path.Combine(toolFolder, "steamcmd.exe");
            File.WriteAllText(tool, "fixture");
            var install = Folder("selected");
            manager.CheckTarget(install, tool);
            manager.CheckTarget(Folder("profile", "installations", Guid.NewGuid().ToString("N")), tool);
            Refused(() => manager.CheckTarget(manager.Store.Saves, tool));
            Refused(() => manager.CheckTarget(Folder("profile", "installations"), tool));
            Refused(() => manager.CheckTarget(toolFolder.ToUpperInvariant(), tool));
            Refused(() => manager.CheckTarget(Folder("tool", "nested"), tool));
            Refused(() => manager.CheckTarget(AppContext.BaseDirectory, tool));
            File.WriteAllText(Path.Combine(Folder("selected", "nested"), "valheim_server.exe"), "fixture");
            Refused(() => Server.CheckTree(install));
        }
        finally { Directory.Delete(dir, true); }
    }
    [STAThread]
    static int Main(string[] args)
    {
        if (args is ["--guard", var id]) return CpuLease.Watch(id);
        if (args is ["--synthetic"])
        {
            using var done = new ManualResetEventSlim();
            Console.CancelKeyPress += (_, e) => { e.Cancel = true; done.Set(); };
            Console.WriteLine("synthetic-ready");
            Console.Out.Flush();
            return done.Wait(TimeSpan.FromSeconds(35)) ? 0 : 8;
        }
        if (args is ["--control"])
        {
            using var child = WindowsHost.Create(Environment.ProcessPath!, ["--synthetic"]);
            WindowsHost.StartServer(child);
            var output = child.StandardOutput.ReadLineAsync();
            Verify(output.Wait(5000) && output.Result == "synthetic-ready", "isolated console");
            using (var lease = new CpuLease(child))
            {
                lease.Tick(true);
                Verify(lease.IsRestricted() && lease.State.StartsWith("Idle CPU"), "job assignment and cap");
                lease.Tick(false);
                Verify(!lease.IsRestricted() && lease.State == "Full speed", "job release");
                lease.Tick(true);
                Verify(lease.IsRestricted(), "second cap");
                Thread.Sleep(5000);
                // Query before another Tick can remove the cap itself.
                Verify(!lease.IsRestricted(), "independent watchdog release");
                lease.Tick(true);
                Verify(lease.State.StartsWith("Full speed"), "expired watchdog");
                Verify(!lease.IsRestricted(), "job rate after lease");
            }
            WindowsHost.Interrupt(child);
            Verify(child.WaitForExit(5000) && child.ExitCode == 0, "Ctrl+C");
            return 0;
        }
        try
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            app.Resources = new ResourceDictionary { Source = new Uri("pack://application:,,,/UVSM;component/Theme.xaml") };
            var sample = new Window { Content = Views.Box(Views.Text("QA"), Views.Btn("Test", () => { })), Width = 820, Height = 540 };
            sample.Measure(new Size(820, 540)); sample.Arrange(new Rect(0, 0, 820, 540));
            Verify(LocalData.Documents().Length == 3, "embedded and loose notices");
            CheckLocalFiles();
            Console.WriteLine("PASS WPF, notices, synthetic receipts, DPAPI, stale settings and installation boundaries");
            // The worker detaches from its console. Keep this parent attached to the user's terminal.
            using var worker = Process.Start(new ProcessStartInfo(Environment.ProcessPath!)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                ArgumentList = { "--control" }
            })!;
            Verify(worker.WaitForExit(45000) && worker.ExitCode == 0, "private Ctrl+C, job rate, release and watchdog");
            Console.WriteLine("PASS isolated synthetic server shutdown, job cap and watchdog");
            return 0;
        }
        catch (Exception e)
        {
            Console.Error.WriteLine("FAIL Windows smoke check (" + e.GetType().Name + "). Keep diagnostics private.");
            return 1;
        }
    }
}
