global using System;
global using System.Collections.Generic;
global using System.Diagnostics;
global using System.IO;
global using System.Linq;
global using System.Text;
global using System.Threading;
global using System.Threading.Tasks;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;

namespace UVSM;

internal static class WindowsHost
{
    [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);
    [DllImport("kernel32.dll")] static extern bool AllocConsole();
    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern bool SetConsoleCtrlHandler(IntPtr handler, bool ignore);
    [DllImport("kernel32.dll")] static extern bool GenerateConsoleCtrlEvent(uint signal, uint group);
    [DllImport("kernel32.dll")] static extern uint GetConsoleProcessList([Out] uint[] ids, uint size);
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint state);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern uint GetLongPathName(string path, StringBuilder buffer, uint size);

    // Expand existing 8.3 aliases before comparing protected directory trees.
    internal static string FullFolder(string folder)
    {
        Safety.Local(folder);
        var path = Path.TrimEndingDirectorySeparator(Path.GetFullPath(folder));
        var buffer = new StringBuilder(32768);
        var length = GetLongPathName(path, buffer, (uint)buffer.Capacity);
        if (length == 0 || length >= buffer.Capacity || !Directory.Exists(path) || Path.GetDirectoryName(path) == null)
            throw new UserError("Choose a dedicated local folder whose full name can be verified.");
        return buffer.ToString();
    }

    public static void StayAwake(bool active) => SetThreadExecutionState(active ? 0x80000001u : 0x80000000u);

    public static Process Create(string file, IEnumerable<string> args)
    {
        var info = new ProcessStartInfo(file)
        {
            WorkingDirectory = Path.GetDirectoryName(file)!,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        foreach (var arg in args) info.ArgumentList.Add(arg);
        return new Process { StartInfo = info };
    }

    public static void StartServer(Process server)
    {
        // Give the child a private console. Do not attach terminal sessions or shell scripts.
        FreeConsole();
        if (!AllocConsole()) throw new UserError("Cannot allocate a private console. No server started.");
        try
        {
            server.StartInfo.Environment["SteamAppId"] = "892970";
            if (!server.Start()) throw new UserError("Could not launch the dedicated server.");
        }
        finally { FreeConsole(); }
    }

    public static void Interrupt(Process owned)
    {
        if (owned.HasExited) return;
        if (!AttachConsole((uint)owned.Id)) throw new UserError("Cannot access the server console. Use Ctrl+C in its own window, then wait for exit.");
        try
        {
            uint[] ids = new uint[3];
            if (owned.HasExited || GetConsoleProcessList(ids, 3) != 2 ||
                !ids.Contains((uint)owned.Id) || !ids.Contains((uint)Environment.ProcessId) ||
                !SetConsoleCtrlHandler(IntPtr.Zero, true) || !GenerateConsoleCtrlEvent(0, 0))
                throw new UserError("Could not isolate the server console. No forced termination. Use Ctrl+C in the dedicated server console.");
            Thread.Sleep(150);
        }
        finally { FreeConsole(); SetConsoleCtrlHandler(IntPtr.Zero, false); }
    }
}

// The guard can only remove a limit on a private UVSM job. It never opens a PID.
internal sealed class CpuLease : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] struct Rate { public uint Flags, Value; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateJobObject(IntPtr attrs, string name);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern SafeFileHandle OpenJobObject(uint access, bool inherit, string name);
    [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);
    [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref Rate info, int bytes);
    [DllImport("kernel32.dll")] static extern bool QueryInformationJobObject(SafeFileHandle job, int kind, out Rate info, int bytes, IntPtr returned);
    internal bool IsRestricted()
    {
        if (!QueryInformationJobObject(job, 15, out var rate, 8, IntPtr.Zero)) throw new IOException();
        return (rate.Flags & 1) != 0;
    }
    const string Prefix = @"Local\UVSM-CPU-";
    readonly string name = Guid.NewGuid().ToString("N");
    readonly SafeFileHandle job;
    Process? guard;
    bool capped, unavailable;
    public string State { get; private set; } = "Full speed";
    static bool Change(SafeFileHandle job, uint value)
    {
        var rate = new Rate { Flags = value == 0 ? 0u : 5u, Value = value };
        return SetInformationJobObject(job, 15, ref rate, 8);
    }

    public CpuLease(Process server)
    {
        job = CreateJobObject(IntPtr.Zero, Prefix + name);
        if (job.IsInvalid || !AssignProcessToJobObject(job, server.Handle))
        {
            unavailable = true;
            State = "Full speed · limiter unavailable";
        }
    }

    public static int Watch(string id)
    {
        if (!Guid.TryParseExact(id, "N", out _)) return 2;
        using var handle = OpenJobObject(2, false, Prefix + id);
        if (handle.IsInvalid) return 3;
        try
        {
            Console.WriteLine("ready");
            Console.Out.Flush();
            while (true)
            {
                var read = Task.Run(Console.ReadLine);
                if (!read.Wait(3500) || read.Result != "pulse") break;
            }
        }
        finally { Change(handle, 0); }
        return 0;
    }

    public void Tick(bool allow)
    {
        if (unavailable) return;
        if (!allow) { Release(); return; }
        try
        {
            if (guard == null)
            {
                guard = WindowsHost.Create(Environment.ProcessPath!, ["--guard", name]);
                guard.StartInfo.CreateNoWindow = true;
                guard.Start();
                var line = guard.StandardOutput.ReadLineAsync();
                if (!line.Wait(1500) || line.Result != "ready") throw new IOException();
            }
            if (guard.HasExited) throw new IOException();
            guard.StandardInput.WriteLine("pulse");
            guard.StandardInput.Flush();
            if (!capped)
            {
                var rate = (uint)Math.Max(1, Math.Round(500.0 / Environment.ProcessorCount));
                if (guard.HasExited || !Change(job, rate)) throw new IOException();
                capped = true;
            }
            State = "Idle CPU cap active · target 5% of one core";
        }
        catch
        {
            Release();
            unavailable = true;
            State = capped ? "Check CPU limit · stop server safely" : "Full speed · limiter unavailable";
        }
    }

    public void Release()
    {
        if (capped && Change(job, 0)) capped = false;
        if (guard != null)
        {
            try { guard.StandardInput.Close(); guard.WaitForExit(600); } catch { }
            guard.Dispose(); guard = null;
        }
        if (!unavailable) State = capped ? "Check CPU limit · stop server safely" : "Full speed";
    }
    public void Dispose() { Release(); job.Dispose(); }
}

internal sealed class LocalData(string root)
{
    public readonly string Root = root;
    string Config => Path.Combine(Root, "profile.json");
    string Receipt => Path.Combine(Root, "acceptance.json");
    byte[]? last;
    record Acceptance(string Digest, DateTimeOffset At);
    public static readonly string[] Files = ["LICENSE", "USE_TERMS.md", "PRIVACY_AND_THIRD_PARTIES.md"];
    public static string[] Documents()
    {
        return Files.Select(f =>
        {
            using var s = typeof(LocalData).Assembly.GetManifestResourceStream(f) ?? throw new UserError("Required notice missing.");
            using var buffer = new MemoryStream();
            s.CopyTo(buffer);
            var baked = buffer.ToArray();
            var path = Path.Combine(AppContext.BaseDirectory, f);
            if (!File.Exists(path) || baked.Length < 100 || !File.ReadAllBytes(path).SequenceEqual(baked))
                throw new UserError("The notices are missing or changed. Re-extract the complete package.");
            return Encoding.UTF8.GetString(baked);
        }).ToArray();
    }
    public static string Digest(string[] docs) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join('\0', docs))));
    public bool Accepted(string digest)
    {
        Safety.Local(Receipt);
        try { return File.Exists(Receipt) && JsonSerializer.Deserialize<Acceptance>(File.ReadAllBytes(Receipt))?.Digest == digest; }
        catch (JsonException) { return false; }
    }
    public void Accept(string digest) => Safety.Write(Receipt, JsonSerializer.SerializeToUtf8Bytes(new Acceptance(digest, DateTimeOffset.UtcNow)));
    public Profile? Load()
    {
        Safety.Local(Config);
        if (!Path.Exists(Config)) { last = null; return null; }
        Safety.Regular(Config);
        try
        {
            var bytes = File.ReadAllBytes(Config);
            var p = JsonSerializer.Deserialize<Profile>(bytes, new JsonSerializerOptions { RespectNullableAnnotations = true })
                ?? throw new JsonException();
            p.Validate(Unlock(p));
            last = bytes;
            return p;
        }
        catch (Exception e) when (e is JsonException or FormatException or CryptographicException)
        {
            throw new UserError("Cannot read the saved settings or unlock the password for this Windows account. Preserve the profile and backups.");
        }
    }
    public void Unchanged()
    {
        Safety.Local(Config);
        if (last == null ? Path.Exists(Config) : !File.Exists(Config) || !last.SequenceEqual(File.ReadAllBytes(Config)))
            throw new UserError("Settings changed outside the app. Reopen before continuing.");
    }
    public void Save(Profile p)
    {
        p.Validate(Unlock(p));
        Unchanged();
        var bytes = JsonSerializer.SerializeToUtf8Bytes(p);
        Safety.Write(Config, bytes, last != null);
        last = bytes;
    }
    public static string Protect(string s)
    {
        var raw = Encoding.UTF8.GetBytes(s);
        try { return Convert.ToBase64String(ProtectedData.Protect(raw, null, DataProtectionScope.CurrentUser)); }
        finally { CryptographicOperations.ZeroMemory(raw); }
    }
    public static string Unlock(Profile p)
    {
        var raw = ProtectedData.Unprotect(Convert.FromBase64String(p.ProtectedJoin), null, DataProtectionScope.CurrentUser);
        try { return Encoding.UTF8.GetString(raw); }
        finally { CryptographicOperations.ZeroMemory(raw); }
    }
}
