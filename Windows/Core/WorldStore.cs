using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace UVSM;

public record World(string Root, string Name, bool Chunks, string[] Files)
{
    public string[] Parts => Chunks ? [Name] : [Name + ".db", Name + ".fwl"];
    public long Size => Files.Sum(f => new FileInfo(f).Length);

    public static bool Exists(string root, string name)
    {
        Safety.Name(name);
        Safety.Local(root);
        foreach (var suffix in new[] { "", ".db", ".fwl", ".db.new", ".fwl.new" })
        {
            var p = Path.Combine(root, name + suffix);
            Safety.Local(p);
            if (Path.Exists(p)) return true;
        }
        return false;
    }

    public static World Inspect(string root, string name)
    {
        Safety.Name(name);
        Safety.Local(root);
        var path = Path.Combine(root, name);
        Safety.Local(path);
        if (Path.Exists(path + ".db.new") || Path.Exists(path + ".fwl.new"))
            throw new UserError("A save is incomplete. Wait for saving to finish and check your recovery copies.");
        var chunks = Directory.Exists(path);
        // On a case-insensitive volume a second spelling must not fork the snapshot history.
        void ExactPart(string leaf)
        {
            if (OperatingSystem.IsWindows() && !Directory.EnumerateFileSystemEntries(root, leaf)
                .Any(f => Path.GetFileName(f) == leaf))
                throw new UserError("Use the exact spelling and capitalization of the saved world and its files.");
        }
        string[] files;
        if (chunks)
        {
            ExactPart(name);
            if (Path.Exists(path + ".db") || Path.Exists(path + ".fwl"))
                throw new UserError("Both storage formats exist. Keep both copies and isolate one format first.");
            files = Directory.GetFileSystemEntries(path).OrderBy(f => Path.GetFileName(f), StringComparer.Ordinal).ToArray();
            if (!files.Any(f => f.EndsWith(".chunk", StringComparison.OrdinalIgnoreCase)) ||
                !files.Any(f => Path.GetExtension(f).ToLowerInvariant() is ".fwl2" or ".fwl"))
                throw new UserError("Choose the complete world folder with its chunks and metadata.");
        }
        else
        {
            if (File.Exists(path) || !File.Exists(path + ".db") || !File.Exists(path + ".fwl"))
                throw new UserError("No complete world found. Start and save the world first, or choose a complete world copy.");
            ExactPart(name + ".db");
            ExactPart(name + ".fwl");
            files = [path + ".db", path + ".fwl"];
        }
        HashSet<string> names = new(StringComparer.OrdinalIgnoreCase);
        foreach (var file in files)
        {
            Safety.Regular(file);
            var leaf = Path.GetFileName(file);
            Safety.FileName(leaf);
            if (chunks && leaf.EndsWith(".new", StringComparison.OrdinalIgnoreCase))
                throw new UserError("An unfinished chunk save is present. Preserve all files and wait for saving to finish.");
            if (!names.Add(leaf)) throw new UserError("Duplicate filenames in the world.");
            if ((!chunks || Path.GetExtension(file).ToLowerInvariant() is ".fwl" or ".fwl2") && new FileInfo(file).Length == 0)
                throw new UserError("Empty world file. Use a verified backup.");
        }
        return new(root, name, chunks, files);
    }

    public string Digest()
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        byte[] buffer = new byte[131072];
        foreach (var file in Files)
        {
            Safety.Regular(file);
            using var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var filename = Encoding.UTF8.GetBytes(Path.GetFileName(file));
            hash.AppendData(BitConverter.GetBytes(filename.Length));
            hash.AppendData(filename);
            hash.AppendData(BitConverter.GetBytes(input.Length));
            int n;
            while ((n = input.Read(buffer)) > 0) hash.AppendData(buffer.AsSpan(0, n));
        }
        return Convert.ToHexString(hash.GetHashAndReset());
    }

    public void CopyTo(string root, string expected)
    {
        Safety.Space(root, Size);
        var dest = Safety.Folder(Chunks ? Path.Combine(root, Name) : root);
        foreach (var source in Files)
        {
            Safety.Regular(source);
            File.Copy(source, Path.Combine(dest, Path.GetFileName(source)), false);
        }
        if (Inspect(root, Name).Digest() != expected || Inspect(Root, Name).Digest() != expected)
            throw new UserError("World files changed during the copy. Retry after a completed save or while stopped.");
    }
}

public record Snapshot(string Id, string World, DateTimeOffset Created, long Bytes, string Hash, string Tag);

public sealed class WorldStore
{
    public string Saves { get; }
    public string Live { get; }
    public string Backups { get; }
    readonly string transactions;
    public WorldStore(string root)
    {
        Saves = Safety.Folder(Path.Combine(root, "saves"));
        Live = Safety.Folder(Path.Combine(Saves, "worlds_local"));
        Backups = Safety.Folder(Path.Combine(root, "backups"));
        transactions = Safety.Folder(Path.Combine(root, "recovery"));
    }
    public void Ready()
    {
        Safety.Local(transactions);
        if (Directory.EnumerateFileSystemEntries(transactions, "pending-*").Any())
            throw new UserError("An interrupted world change needs manual inspection. Keep all files in recovery, backups and saves. See Help.");
    }

    static string SnapshotPath(string root, string id)
    {
        if (!Guid.TryParseExact(id, "N", out _)) throw new UserError("Invalid snapshot identifier.");
        var dir = Path.Combine(root, id);
        Safety.Local(dir);
        return dir;
    }
    static Snapshot Read(string dir)
    {
        var file = Path.Combine(dir, "manifest.json");
        Safety.Regular(file);
        if (new FileInfo(file).Length > 4096) throw new UserError("Invalid snapshot manifest.");
        var s = JsonSerializer.Deserialize<Snapshot>(File.ReadAllBytes(file));
        if (s == null || s.Id != Path.GetFileName(dir) || !Guid.TryParseExact(s.Id, "N", out _) ||
            s.Hash?.Length != 64 || s.Tag is not ("" or "pre-update" or "pre-restore"))
            throw new UserError("Invalid snapshot manifest.");
        Safety.Name(s.World);
        return s;
    }
    public Snapshot[] List(string world)
    {
        Safety.Local(Backups);
        var result = new List<Snapshot>();
        foreach (var dir in Directory.EnumerateDirectories(Backups))
        {
            if (!Guid.TryParseExact(Path.GetFileName(dir), "N", out _)) continue;
            try { var item = Read(dir); if (item.World == world) result.Add(item); }
            catch (Exception ex) when (ex is UserError or JsonException or IOException or UnauthorizedAccessException) { }
        }
        return result.OrderByDescending(s => s.Created).ToArray();
    }
    public Snapshot? Backup(string name, int keep, string tag = "")
    {
        Ready();
        if (keep < 1 || tag is not ("" or "pre-restore" or "pre-update")) throw new UserError("Invalid backup settings.");
        var src = World.Inspect(Live, name);
        var hash = src.Digest();
        var older = List(name).Where(s => s.Tag == "").ToArray();
        if (tag == "")
            foreach (var item in older.Where(s => s.Hash == hash))
                try
                {
                    if (World.Inspect(Path.Combine(SnapshotPath(Backups, item.Id), "data"), name).Digest() == hash) return null;
                }
                catch (Exception ex) when (ex is UserError or IOException or UnauthorizedAccessException) { }
        var snapshot = new Snapshot(Guid.NewGuid().ToString("N"), name, DateTimeOffset.UtcNow, src.Size, hash, tag);
        var staging = Safety.Folder(Path.Combine(Backups, "stage-" + snapshot.Id));
        var data = Safety.Folder(Path.Combine(staging, "data"));
        src.CopyTo(data, hash);
        Safety.Write(Path.Combine(staging, "manifest.json"), JsonSerializer.SerializeToUtf8Bytes(snapshot), false);
        Directory.Move(staging, SnapshotPath(Backups, snapshot.Id));
        if (tag == "")
            foreach (var item in older.Skip(keep - 1))
            {
                var from = SnapshotPath(Backups, item.Id);
                if (Read(from) != item) throw new UserError("Backup list changed. Reload it before continuing.");
                var retired = Safety.Folder(Path.Combine(Backups, "Retired"));
                Directory.Move(from, SnapshotPath(retired, item.Id));
            }
        return snapshot;
    }

    public void Restore(string name, Snapshot requested)
    {
        Ready();
        var dir = SnapshotPath(Backups, requested.Id);
        var saved = Read(dir);
        if (saved != requested || saved.World != name) throw new UserError("Select an unchanged backup of the current world.");
        var src = World.Inspect(Path.Combine(dir, "data"), name);
        if (src.Digest() != saved.Hash) throw new UserError("Snapshot checksum mismatch. Keep the original and choose a different copy.");
        var current = World.Inspect(Live, name);
        if (current.Chunks != src.Chunks) throw new UserError("The two storage formats differ. Restore into a separate test profile.");
        Safety.Space(Live, src.Size + current.Size);
        var before = Backup(name, 1, "pre-restore")!;
        Switch(src, saved.Hash, before.Hash);
    }

    public Profile Import(string selected, Profile profile, string password)
    {
        Ready();
        var (src, updated) = WorldImport.Select(selected, profile);
        updated.Validate(password);
        var digest = src.Digest();
        if (World.Exists(Live, src.Name))
        {
            if (World.Inspect(Live, src.Name).Digest() != digest)
                throw new UserError("A different world already has this name. Import cancelled without replacement.");
        }
        else Switch(src, digest, null);
        return updated;
    }

    // Keep a durable, visible stop marker until both halves have moved and passed verification.
    void Switch(World src, string hash, string? previous)
    {
        var id = Guid.NewGuid().ToString("N");
        var staging = Safety.Folder(Path.Combine(transactions, "staging-" + id));
        // Keep all world names, including "original", outside the transaction's own namespace.
        src.CopyTo(Safety.Folder(Path.Combine(staging, "incoming")), hash);
        Safety.Folder(Path.Combine(staging, "original"));
        if (previous == null ? World.Exists(Live, src.Name) : World.Inspect(Live, src.Name).Digest() != previous)
            throw new UserError("The destination changed. Retry from a verified copy.");
        var pending = Path.Combine(transactions, "pending-" + id);
        Directory.Move(staging, pending);
        var original = Path.Combine(pending, "original");
        var incoming = Path.Combine(pending, "incoming");
        var moved = new List<string>();
        var installed = new List<string>();
        void Move(string from, string to, string part)
        {
            var a = Path.Combine(from, part);
            var b = Path.Combine(to, part);
            Safety.Local(a); Safety.Local(b);
            if (src.Chunks) Directory.Move(a, b); else File.Move(a, b);
        }
        try
        {
            if (previous != null)
                foreach (var part in src.Parts) { Move(Live, original, part); moved.Add(part); }
            foreach (var part in src.Parts) { Move(incoming, Live, part); installed.Add(part); }
            if (World.Inspect(Live, src.Name).Digest() != hash) throw new UserError("Verification failed.");
            Directory.Move(pending, Path.Combine(transactions, "completed-" + id));
        }
        catch
        {
            try
            {
                foreach (var part in installed) Move(Live, incoming, part);
                foreach (var part in moved) Move(original, Live, part);
                if (previous != null && World.Inspect(Live, src.Name).Digest() != previous) throw new IOException();
                Directory.Move(pending, Path.Combine(transactions, "rolled-back-" + id));
            }
            catch { throw new UserError("Recovery required. Keep the server stopped and preserve all recovery folders."); }
            throw new UserError("The switch failed. Previous files were retained. Inspect recovery before continuing.");
        }
    }
}
