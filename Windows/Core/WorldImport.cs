using System.Text;
using System.Text.RegularExpressions;

namespace UVSM;

public static class WorldImport
{
    public static (World, Profile) Select(string path, Profile destination)
    {
        path = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        Safety.Local(path);
        var p = destination with { Keys = new(StringComparer.OrdinalIgnoreCase), Preset = "", Modifiers = [] };
        var script = Path.Combine(path, "start_headless_server.bat");
        string? name = null;
        var nested = Path.Combine(path, "worlds_local");
        Safety.Local(nested);
        if (Directory.Exists(nested))
        {
            if (File.Exists(script))
            {
                Safety.Regular(script);
                if (new FileInfo(script).Length > 262144) throw new UserError("Choose the world folder directly.");
                var line = File.ReadLines(script).Select(l => l.Trim()).LastOrDefault(l =>
                    Regex.IsMatch(l, @"(?i)^(?!@?(?:rem |echo |::|#)).*valheim_server.*\s-world\s"));
                if (line != null)
                {
                    // Parse data only. Never execute the script or import its credentials or installation paths.
                    var args = Regex.Matches(line, "\"([^\"]*)\"|\\S+").Select(m => m.Value.Trim('"')).ToArray();
                    for (int i = 0; i < args.Length; i++)
                    {
                        string Next() => ++i < args.Length ? args[i] : throw new UserError("Incomplete script. Choose the world directly.");
                        switch (args[i].ToLowerInvariant())
                        {
                            case "-world": name = Next(); Safety.Name(name); break;
                            case "-name": case "-password": case "-savedir": case "-logfile": Next(); break;
                            case "-preset": p = p with { Preset = Next().ToLowerInvariant() }; break;
                            case "-modifier": var key = Next(); p.Modifiers[key] = Next(); break;
                            case "-setkey":
                                var pair = Next().Split(' ', 2, StringSplitOptions.TrimEntries);
                                var v = pair.Length > 1 ? pair[1] : "";
                                if (pair.Length == 1 && i + 1 < args.Length && Regex.IsMatch(args[i + 1], @"^[+-]?[\d.]+([eE][+-]?\d+)?$")) v = Next();
                                p.Keys[KeySpec.Canonical(pair[0])] = v;
                                break;
                        }
                    }
                }
            }
            path = nested;
        }
        if (name == null && Directory.EnumerateFiles(path, "*.chunk").Any())
        {
            name = Path.GetFileName(path);
            path = Path.GetDirectoryName(path)!;
        }
        if (name == null)
        {
            List<string> names = [];
            foreach (var entry in Directory.EnumerateFileSystemEntries(path))
            {
                Safety.Local(entry);
                if (Path.GetFileName(entry).Contains("_backup_", StringComparison.OrdinalIgnoreCase)) continue;
                if (Directory.Exists(entry) && Directory.EnumerateFiles(entry, "*.chunk").Any()) names.Add(Path.GetFileName(entry));
                else if (entry.EndsWith(".fwl", StringComparison.OrdinalIgnoreCase)) names.Add(Path.GetFileNameWithoutExtension(entry));
            }
            if (names.Count != 1) throw new UserError("Choose one complete world folder or a folder containing only one classic world pair.");
            name = names[0];
        }
        var src = World.Inspect(path, name);
        if (p.Keys.Count == 0) p = p with { Keys = Metadata(src) };
        if (p.Keys.ContainsKey("noheavysnow")) p.Keys.Remove("allheavysnow");
        return (src, p with { World = name });
    }
    public static Dictionary<string, string> Metadata(World src)
    {
        Dictionary<string, string> keys = new(StringComparer.OrdinalIgnoreCase);
        {
            var meta = src.Files.Last(f => Path.GetExtension(f).ToLowerInvariant() is ".fwl" or ".fwl2");
            if (new FileInfo(meta).Length <= 4 * 1024 * 1024)
            {
                var text = Encoding.ASCII.GetString(File.ReadAllBytes(meta));
                foreach (var k in KeySpec.All)
                {
                    var pattern = @"(?<![a-zA-Z0-9_])" + k.Name + (k.Kind == "toggle" ? @"(?![a-zA-Z0-9_])" : @"\s+([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)");
                    var m = Regex.Match(text, pattern, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
                    if (m.Success) keys[k.Name] = k.Kind == "toggle" ? "" : m.Groups[1].Value;
                }
            }
        }
        if (keys.ContainsKey("noheavysnow")) keys.Remove("allheavysnow");
        return keys;
    }
}
