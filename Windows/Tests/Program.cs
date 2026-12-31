using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Text.Json;
using UVSM;

var basePath = Path.GetTempPath();
if (OperatingSystem.IsMacOS() && basePath.StartsWith("/var/")) basePath = "/private" + basePath;
var root = Path.Combine(basePath, "UVSM-fixtures-" + Guid.NewGuid().ToString("N"));
Safety.Folder(root);
int passed = 0;
void Test(string name, Action f)
{
    try { f(); Console.WriteLine("PASS " + name); passed++; }
    catch (Exception e) { Console.Error.WriteLine("FAIL " + name + " (" + e.GetType().Name + ")"); Environment.ExitCode = 1; }
}
void Check(bool ok) { if (!ok) throw new Exception("Assertion failed"); }
void Reject(Action f)
{
    try { f(); }
    catch (Exception e) when (e is UserError or IOException) { return; }
    throw new Exception("Did not reject");
}
var p = new Profile { Name = "Fjord Camp", World = "Pine", Port = 2460 };
string secret = "qa-" + Guid.NewGuid().ToString("N");
var data = new WorldStore(Path.Combine(root, "managed"));
string Live(string leaf) => Path.Combine(data.Live, leaf);
string Fixture(string name) => Safety.Folder(Path.Combine(root, name));
string Classic(string name, string? selected = null)
{
    var folder = selected ?? Fixture(name);
    File.WriteAllText(Path.Combine(folder, name + ".db"), "synthetic");
    File.WriteAllText(Path.Combine(folder, name + ".fwl"), "teleportall\0staminarate 25.5");
    return folder;
}
string Chunks(string name)
{
    var folder = Fixture(name);
    File.WriteAllText(Path.Combine(folder, "_main.1.fwl2"), "worldlevel 2");
    File.WriteAllText(Path.Combine(folder, "0.chunk"), "abc");
    File.WriteAllText(Path.Combine(folder, "_main.1.db2"), "abc");
    File.WriteAllText(Path.Combine(folder, "_main.1.ok"), "");
    return folder;
}
try
{
    Test("40 built-in keys and six categories", () =>
    {
        Check(KeySpec.All.Length == 40 && KeySpec.All.Select(k => k.Group).Distinct().Count() == 6);
        Check(KeySpec.All.DistinctBy(k => k.Name).Count() == 40);
    });
    Test("all catalog keys launch in one argument", () =>
    {
        foreach (var spec in KeySpec.All)
        {
            string value = spec.Kind switch { "percent" => "25.5", "integer" => "10", _ => "" };
            var args = (p with { Keys = new() { { spec.Name.ToUpperInvariant(), value } } }).Launch(secret, data.Saves);
            Check(args[^2] == "-setkey" && args[^1] == (spec.Name + " " + value).TrimEnd());
        }
    });
    Test("reset precedes preset, modifiers and custom keys", () =>
    {
        var c = p with { Keys = new() { { "skillgainrate", "0" }, { "demo", "two words" } }, Preset = "easy", Modifiers = new() { { "raids", "none" } } };
        var a = c.Launch(secret, data.Saves);
        Check(a.TakeLast(10).SequenceEqual(new[] { "-preset", "easy", "-modifier", "raids", "none", "-setkey", "skillgainrate 0", "-setkey", "demo two words" }.Prepend("-resetmodifiers")));
        Check(a.Contains("-crossplay") && a[Array.IndexOf(a, "-savedir") + 1] == data.Saves);
    });
    Test("finite rates and world level", () =>
    {
        foreach (var v in new[] { "NaN", "Infinity", "1e99", "", "1,2" }) Reject(() => KeySpec.Check("staminarate", v));
        foreach (var v in new[] { "0", "25.5", "100", "-2", "1e2" }) KeySpec.Check("staminarate", v);
        foreach (var v in new[] { "11", "-1", "2.5" }) Reject(() => KeySpec.Check("worldlevel", v));
        KeySpec.Check("worldlevel", "0");
    });
    Test("ambiguous and invalid keys", () =>
    {
        Reject(() => (p with { Keys = new() { { "noheavysnow", "" }, { "allheavysnow", "" } } }).Validate(secret));
        Reject(() => (p with { Keys = new() { { "fire", "" }, { "Fire", "" } } }).Validate(secret));
        Reject(() => KeySpec.Check("-password", ""));
        Reject(() => KeySpec.Check("bad key", ""));
        Reject(() => KeySpec.Check("custom", "a\nb"));
    });
    Test("unsafe Windows world names", () =>
    {
        foreach (var n in new[] { "", ".", "..", "../no", "a\\b", "bad:name", "a*", "NUL", "con.txt", "COM1", " LPT2", "x.", "x ", "x\0y", ".hidden", "lpt².log" }) Reject(() => Safety.Name(n));
    });
    Test("identity and scheduling validation", () =>
    {
        Reject(() => p.Validate("tiny"));
        Reject(() => p.Validate(p.Name));
        Reject(() => (p with { Port = 65535 }).Validate(secret));
        Reject(() => (p with { AutoSave = 59 }).Validate(secret));
        Reject(() => (p with { Plan = new() { Interval = 0 } }).Validate(secret));
        Reject(() => (p with { Plan = new() { UpdateMode = Update.Daily } }).Validate(secret));
        (p with { Port = 65534, AutoSave = 60 }).Validate(secret);
        Check(!JsonSerializer.Serialize(p).Contains(secret));
    });
    Test("scheduled authorization stays with the selected installation", () =>
    {
        var a = p with { Server = "one", Steam = "tool", Plan = new() { UpdateMode = Update.Daily } };
        Check(Profile.PlanForInstallation(a, "two", "tool").UpdateMode == Update.Manual);
        Check(Profile.PlanForInstallation(a, "one", "other").UpdateMode == Update.Manual);
        Check(Profile.PlanForInstallation(a, "one", "tool").UpdateMode == Update.Daily);
    });
    Test("SteamCMD anonymous arguments and confirmation", () =>
    {
        var a = Profile.InstallArgs("folder with spaces");
        Check(a.SequenceEqual(new[] { "+force_install_dir", "folder with spaces", "+login", "anonymous", "+app_update", "896660", "validate", "+quit" }));
        Check(Profile.Installed("Success! App '896660' fully installed.") && Profile.Installed("Success! App '896660' already up to date."));
        Check(!Profile.Installed("Success! App 'other' fully installed."));
    });
    Test("SteamCMD bootstrap failure is distinct from install success", () =>
    {
        const string missing = "ERROR! Failed to install app '896660' (Missing configuration)";
        Check(Profile.MissingInstallConfiguration(missing) && !Profile.Installed(missing));
        Check(!Profile.MissingInstallConfiguration("Failed to install app 'other' (Missing configuration)"));
        Check(!Profile.MissingInstallConfiguration("Failed to install app '896660' (Disk write failure)"));
        Check(!Profile.Installed("Update complete"));
    });
    Test("connection before registration on a newly generated world", () =>
    {
        var s = new Session();
        s.Read("Game server connected", 15000);
        Check(s.Connected && !s.Ready && !s.Empty(32000) && !s.CanLimit(32000));
        s.Read("Opened Steam server", 32000);
        Check(!s.Ready);
        s.Read("Loading: Done. Total seconds sinze ZNet start:", 32001);
        Check(s.Ready && !s.CanLimit(47000) && s.CanLimit(47001));
        s.Read("Game server disconnected", 47002);
        Check(!s.Ready && !s.Connected && !s.CanLimit(50000));
    });
    Test("console privacy", () =>
    {
        foreach (var line in new[] { "-password " + secret, "+login account", "api_key=" + secret, "Authorization: " + secret, "refresh_token=" + secret, "x " + secret })
            Check(!Session.Filter(line, secret).Contains(secret) && !Session.Filter(line, secret).Contains("account"));
        Check(Session.Filter("World saved", secret) == "World saved");
    });
    Test("connection details and session cleanup", () =>
    {
        var s = new Session();
        var endpoint = $"{System.Net.IPAddress.Loopback}:{p.Port}";
        var code = Random.Shared.Next(100000, 1000000).ToString(System.Globalization.CultureInfo.InvariantCulture);
        s.Read($"Game server connected with IP {endpoint} join code {code}", 0);
        Check(s.Code == code && s.Address == endpoint && s.Connected);
        s.Read("Unregister PlayFab server", 1); Check(s.Code == "" && !s.Connected && !s.Ready);
    });
    Test("rejoin, stale disconnect and duplicate events", () =>
    {
        var s = new Session();
        s.Read("Got character ZDOID from Tester : 7:1", 0);
        s.Read("Got character ZDOID from Tester : 7:1", 1);
        Check(s.Joins == 1 && s.Count == 1);
        s.Read("peer disconnected now 0 player", 2);
        s.Read("Got character ZDOID from Tester : 7:2", 3);
        s.Read("Destroying abandoned non persistent zdo 7:1 owner", 4);
        Check(s.Count == 1 && s.Joins == 2 && s.Names.Single() == "Tester");
        s.Read("Destroying abandoned non persistent zdo 7:2 owner", 5);
        Check(s.Count == 0);
        s.Read("Got character ZDOID from Tester : 7:3", 6);
        Check(s.Joins == 3);
    });
    Test("startup, idle grace and join release", () =>
    {
        var s = new Session();
        s.Read("Game server connected", 0);
        s.Read("ZDOMan.LoadChunks done", 10); Check(!s.CanLimit(50000));
        s.Read("is active with 0 players", 50000);
        Check(!s.CanLimit(64999) && s.CanLimit(65000));
        s.Read("Got handshake from client", 66000);
        Check(!s.CanLimit(66000) && !s.Empty(185999));
        s.Read("Got character ZDOID from Sample : 1:2", 67000);
        Check(!s.CanLimit(300000));
        s.Read("Destroying abandoned non persistent zdo 1:2 owner", 301000);
        Check(!s.CanLimit(315999) && s.CanLimit(316000));
    });
    Test("save and network protection", () =>
    {
        var s = new Session(); s.Read("Opened Steam server", 0); s.Read("ZDOMan.LoadChunks done", 0);
        s.Read("PrepareSave:", 20000); Check(!s.CanLimit(22000));
        s.Read("World saved", 24000); Check(s.CanLimit(39000));
        s.Read("PlayFab network error", 41000); Check(!s.CanLimit(90000));
        s.Read("Game server disconnected", 92000); Check(!s.CanLimit(500000));
    });
    var clock = new DateTime(2026, 1, 2, 3, 40, 0);
    Test("defaults, warnings and next day", () =>
    {
        var planner = new Planner(p.Plan, clock);
        var n = planner.Next(false);
        Check(n.Kind == TaskKind.Restart && n.Due.Hour == 4 && p.Plan.Limit && p.Plan.UpdateMode == Update.Manual);
        Check(planner.Warning(n, clock.AddMinutes(5), true) == null);
        foreach (int i in new[] { 15, 5, 1 })
        {
            Check(planner.Warning(n, n.Due.AddMinutes(-i), false) == i);
            Check(planner.Warning(n, n.Due.AddMinutes(-i), false) == null);
        }
        planner.Restarted(n.Due);
        Check(planner.Next(true).Kind == TaskKind.Backup);
    });
    Test("anchored intervals, empty-only and cancellation", () =>
    {
        var plan = new Schedule { RestartMode = Restart.Off, UpdateMode = Update.IfEmpty, Interval = 8 };
        var planner = new Planner(plan, clock);
        planner.Change(plan with { Limit = false }, clock.AddHours(2));
        Check(planner.Next(true) == new NextJob(TaskKind.Update, clock.AddHours(6)));
        Check(planner.Next(false).Kind == TaskKind.Backup);
        planner.Change(plan with { UpdateMode = Update.Manual }, clock.AddHours(3));
        Check(planner.Next(true) == new NextJob(TaskKind.Backup, clock.AddHours(8)));
    });
    Test("classic import, metadata and same-copy retry", () =>
    {
        var source = Classic("Pine");
        var imported = data.Import(source, p, secret);
        Check(imported.Keys["staminarate"] == "25.5" && imported.Keys.ContainsKey("teleportall"));
        data.Import(source, p, secret);
        File.WriteAllText(Path.Combine(source, "Pine.db"), "other");
        Reject(() => data.Import(source, p, secret));
        Check(File.ReadAllText(Live("Pine.db")) == "synthetic");
    });
    Test("checksum, deduplication, recovery and rollback copies", () =>
    {
        var a = data.Backup("Pine", 1)!;
        Check(data.Backup("Pine", 1) == null);
        File.WriteAllText(Live("Pine.db"), "after");
        data.Restore("Pine", a);
        Check(File.ReadAllText(Live("Pine.db")) == "synthetic" && data.List("Pine").Any(s => s.Tag == "pre-restore"));
        Check(Directory.EnumerateFiles(Path.Combine(root, "managed", "recovery"), "Pine.db", SearchOption.AllDirectories).Any(f => File.ReadAllText(f) == "after"));
        Reject(() => data.Restore("Other", a));
        Reject(() => data.Restore("Pine", a with { Id = ".." }));
        File.WriteAllText(Path.Combine(data.Backups, a.Id, "data", "Pine.db"), "broken");
        Reject(() => data.Restore("Pine", a));
        Check(data.Backup("Pine", 1) != null && Directory.Exists(Path.Combine(data.Backups, "Retired", a.Id)));
        Check(data.List("Pine").Any(s => s.Tag == "pre-restore"));
    });
    Test("chunk-world preservation and cross-world retention", () =>
    {
        var source = Chunks("Reed");
        var imported = data.Import(source, p, secret);
        Check(imported.World == "Reed" && imported.Keys["worldlevel"] == "2");
        var snap = data.Backup("Reed", 1)!;
        File.WriteAllText(Live("Reed/0.chunk"), "altered");
        data.Restore("Reed", snap);
        Check(File.ReadAllText(Live("Reed/0.chunk")) == "abc" && File.ReadAllText(Path.Combine(source, "0.chunk")) == "abc");
        Check(data.List("Pine").Length == 2);
        Directory.CreateDirectory(Live("Reed/extra"));
        Reject(() => data.Backup("Reed", 1));
    });
    Test("incomplete and ambiguous inputs", () =>
    {
        var folder = Classic("First");
        File.WriteAllText(Path.Combine(folder, "Another.fwl"), "x");
        Reject(() => data.Import(folder, p, secret));
        var incomplete = Classic("Other");
        File.WriteAllText(Path.Combine(incomplete, "Other.db.new"), "x");
        Reject(() => data.Import(incomplete, p, secret));
        Check(!World.Exists(data.Live, "Other"));
    });
    Test("script is data and does not set destination identity", () =>
    {
        var folder = Fixture("script");
        Classic("South", Safety.Folder(Path.Combine(folder, "worlds_local")));
        File.WriteAllText(Path.Combine(folder, "start_headless_server.bat"),
            "valheim_server.exe -world South -name Other -password " + Guid.NewGuid().ToString("N") + " -port 3000 -preset casual -setkey \"foodrate 50\"");
        var imported = data.Import(folder, p, secret);
        Check(imported.Name == p.Name && imported.Port == p.Port && imported.Preset == "casual" && imported.Keys["foodrate"] == "50");
    });
    Test("copy recheck detects change", () =>
    {
        var input = Classic("Changed");
        var w = World.Inspect(input, "Changed");
        var hash = w.Digest();
        File.WriteAllText(Path.Combine(input, "Changed.db"), "changed version");
        Reject(() => w.CopyTo(Fixture("stage"), hash));
        Check(!World.Exists(data.Live, "Changed"));
    });
    Test("chunk names cannot collide with recovery bookkeeping", () =>
    {
        foreach (var n in new[] { "original", "incoming", "Fjörd 漢" })
        {
            var src = Chunks(n);
            data.Import(src, p, secret);
            var snap = data.Backup(n, 1)!;
            File.WriteAllText(Live(n + "/0.chunk"), "newer");
            data.Restore(n, snap);
            Check(File.ReadAllText(Live(n + "/0.chunk")) == "abc");
            Check(Directory.EnumerateFiles(Path.Combine(root, "managed", "recovery"), "0.chunk", SearchOption.AllDirectories)
                .Any(f => File.ReadAllText(f) == "newer" && Path.GetFileName(Path.GetDirectoryName(f)) == n));
            data.Ready();
        }
    });
    Test("maximum world name still allows classic file extensions", () =>
    {
        var name = new string('x', 200);
        data.Import(Classic(name), p, secret);
        Check(data.Backup(name, 1) != null);
        Reject(() => Safety.Name(name + "x"));
    });
    Test("incomplete chunk writes are preserved and refused", () =>
    {
        var dir = Chunks("Pending");
        File.WriteAllText(Path.Combine(dir, "1.chunk.new"), "writing");
        Reject(() => data.Import(dir, p, secret));
        Check(!World.Exists(data.Live, "Pending") && File.ReadAllText(Path.Combine(dir, "1.chunk.new")) == "writing");
    });
    Test("moved snapshot fails before replacing any live files", () =>
    {
        data.Import(Classic("Moving"), p, secret);
        var a = data.Backup("Moving", 1)!;
        Directory.Move(Path.Combine(data.Backups, a.Id), Path.Combine(root, "elsewhere"));
        File.WriteAllText(Live("Moving.db"), "keep");
        Reject(() => data.Restore("Moving", a));
        Check(File.ReadAllText(Live("Moving.db")) == "keep");
        data.Ready();
    });
    Test("insufficient capacity before staging", () =>
    {
        Reject(() => Safety.Space(data.Live, long.MaxValue));
    });
    if (OperatingSystem.IsWindows())
    {
        Test("local path and device boundaries", () =>
        {
            var prefix = new string(Path.DirectorySeparatorChar, 2);
            var drive = Path.GetPathRoot(root)![..2];
            foreach (var path in new[] { prefix + Path.Combine("invalid.example", "share"), prefix + @"?\" + root, prefix + @".\NUL", drive + "relative", root + ":stream" })
                Reject(() => Safety.Local(path));
        });
        Test("classic rollback on locked second file", () =>
        {
            data.Import(Classic("Locked"), p, secret);
            var a = data.Backup("Locked", 1)!;
            File.WriteAllText(Live("Locked.db"), "newer");
            var before = World.Inspect(data.Live, "Locked").Digest();
            using (File.Open(Live("Locked.fwl"), FileMode.Open, FileAccess.Read, FileShare.Read))
                Reject(() => data.Restore("Locked", a));
            Check(World.Inspect(data.Live, "Locked").Digest() == before);
            Check(data.List("Locked").Any(x => x.Tag == "pre-restore" && x.Hash == before));
            data.Ready();
        });
        Test("world case changes cannot split backup history", () =>
        {
            data.Import(Classic("Fjord"), p, secret);
            Check(data.Backup("Fjord", 1) != null);
            Reject(() => World.Inspect(data.Live, "FJORD"));
            Check(data.List("Fjord").Length == 1);
        });
    }
    if (!OperatingSystem.IsWindows())
        Test("link refusal", () =>
        {
            var source = Classic("Linked");
            var link = Path.Combine(root, "link");
            Directory.CreateSymbolicLink(link, source);
            Reject(() => data.Import(link, p, secret));
            Directory.Delete(link);
        });
    Test("pending recovery blocks writes", () =>
    {
        Directory.CreateDirectory(Path.Combine(root, "managed", "recovery", "pending-example"));
        Reject(() => data.Backup("Pine", 2));
        Reject(() => data.Import(Classic("Another"), p, secret));
    });
    if (args.Length == 1)
        Test("compiled resources and notices", () =>
        {
            var path = Path.GetFullPath(args[0]);
            using var pe = new PEReader(File.OpenRead(Path.Combine(path, "UVSM.dll")));
            var metadata = pe.GetMetadataReader();
            var resources = pe.GetSectionData(pe.PEHeaders.CorHeader!.ResourcesDirectory.RelativeVirtualAddress);
            byte[] Resource(string name)
            {
                var item = metadata.ManifestResources.Select(h => metadata.GetManifestResource(h))
                    .Single(r => metadata.GetString(r.Name) == name);
                var reader = resources.GetReader((int)item.Offset, resources.Length - (int)item.Offset);
                return reader.ReadBytes(reader.ReadInt32());
            }
            foreach (var file in new[] { "LICENSE", "PRIVACY_AND_THIRD_PARTIES.md", "USE_TERMS.md" })
            {
                Check(Resource(file).SequenceEqual(File.ReadAllBytes(Path.Combine(path, file))));
            }
            using var reader = new System.Resources.ResourceReader(new MemoryStream(Resource("UVSM.g.resources")));
            var keys = new List<string>();
            var entries = reader.GetEnumerator();
            while (entries.MoveNext()) keys.Add((string)entries.Key);
            Check(keys.Contains("theme.baml") && keys.Contains("uvsm.ico"));
        });
}
finally
{
    // Only this run's synthetic, randomly allocated test directory.
    Directory.Delete(root, true);
}
Console.WriteLine($"{passed} passed. Exit code {Environment.ExitCode}.");
