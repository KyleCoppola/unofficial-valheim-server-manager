using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace UVSM;

public sealed class UserError(string message) : Exception(message);

public record KeySpec(string Name, string Title, string Summary, string Kind, string Group)
{
    public static readonly KeySpec[] All = JsonSerializer.Deserialize<KeySpec[]>(
        typeof(KeySpec).Assembly.GetManifestResourceStream("WorldKeys.json")!)!;
    public static KeySpec? Find(string name) => All.FirstOrDefault(k => k.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
    public static string Canonical(string name) => Find(name)?.Name ?? name;
    public static void Check(string name, string value)
    {
        if (!Regex.IsMatch(name, @"\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z") || value == null || value.Any(char.IsControl) || value.Contains('"'))
            throw new UserError("Check the key name and value. Use letters, digits, underscores, periods or hyphens in the name.");
        var spec = Find(name);
        switch (spec?.Kind)
        {
            case "toggle" when value.Length != 0:
                throw new UserError($"{spec.Title} is an on/off key.");
            case "integer" when !int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var v) || v is < 0 or > 10:
                throw new UserError("World level must be a whole number from 0 to 10.");
            case "percent" when !float.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out var pct) || !float.IsFinite(pct):
                throw new UserError($"{spec.Title} must be a finite percentage. Use a decimal point for fractions.");
        }
    }
}

public enum Restart { Off, Daily, SixHours }
public enum Update { Manual, Daily, IfEmpty, Countdown }

public sealed record Schedule
{
    public Restart RestartMode { get; init; } = Restart.Daily;
    public TimeOnly RestartAt { get; init; } = new(4, 0);
    public Update UpdateMode { get; init; }
    public TimeOnly UpdateAt { get; init; } = new(5, 0);
    public int Interval { get; init; } = 6;
    public int Keep { get; init; } = 14;
    public bool Quiet { get; init; } = true;
    public bool Limit { get; init; } = true;
    public int MemoryMB { get; init; } = 4096;
}

public sealed record Profile
{
    public string Name { get; init; } = "";
    public string World { get; init; } = "";
    public string ProtectedJoin { get; init; } = "";
    public string Server { get; init; } = "";
    public string Steam { get; init; } = "";
    public int Port { get; init; } = 2456;
    public bool Listed { get; init; }
    public bool Crossplay { get; init; } = true;
    public int AutoSave { get; init; } = 1800;
    public int Rolling { get; init; } = 4;
    public bool JoinSound { get; init; } = true;
    public Schedule Plan { get; init; } = new();
    public Dictionary<string, string> Keys { get; init; } = [];
    public string Preset { get; init; } = "";
    public Dictionary<string, string> Modifiers { get; init; } = [];
    public static readonly string[] Presets = ["normal", "casual", "easy", "hard", "hardcore", "immersive", "hammer"];

    public void Validate(string password)
    {
        Safety.Name(World);
        static bool Invalid(string s) => string.IsNullOrWhiteSpace(s) || s.Trim() != s ||
            s.StartsWith('-') || s.Contains('"') || s.Any(char.IsControl);
        if (Invalid(Name) || Invalid(password) || World.StartsWith('-'))
            throw new UserError("Enter a server name and password. Avoid leading dashes, double quotes, control characters and outer spaces.");
        if (password.Length < 5 || Name.Contains(password, StringComparison.OrdinalIgnoreCase))
            throw new UserError("Use at least five characters for the join password and keep it out of the server name.");
        if (Port is < 1 or > 65534) throw new UserError("Use a game port from 1 to 65534.");
        if (AutoSave < 60 || Rolling < 0) throw new UserError("Autosave needs at least 60 seconds. Rolling copies cannot be negative.");
        if (Plan.Interval is < 1 or > 87600 || Plan.Keep < 1 || Plan.MemoryMB < 2048 ||
            !Enum.IsDefined(Plan.UpdateMode) || !Enum.IsDefined(Plan.RestartMode))
            throw new UserError("Check your schedules. Use 1–87600 hours, at least one active backup and at least 2048 MB.");
        if (Plan.UpdateMode != Update.Manual && Steam.Length == 0)
            throw new UserError("Select SteamCMD in App before enabling scheduled updates.");
        if (Preset.Length != 0 && !Presets.Contains(Preset)) throw new UserError("Choose a supported preset.");
        foreach (var (k, v) in Modifiers)
            if (!Regex.IsMatch(k, @"\A[a-zA-Z0-9_]+\z") || v == null || !Regex.IsMatch(v, @"\A[a-zA-Z0-9_.]+\z"))
                throw new UserError("Check imported modifiers.");
        HashSet<string> seen = new(StringComparer.OrdinalIgnoreCase);
        foreach (var (key, value) in Keys)
        {
            if (!seen.Add(key)) throw new UserError("Remove duplicate world keys.");
            KeySpec.Check(key, value);
        }
        if (seen.Contains("noheavysnow") && seen.Contains("allheavysnow"))
            throw new UserError("Choose only one heavy-snow rule.");
    }

    public string[] Launch(string password, string saveRoot)
    {
        Validate(password);
        static string N(int n) => n.ToString(CultureInfo.InvariantCulture);
        List<string> args = ["-nographics","-batchmode","-name",Name,"-port",N(Port),"-world",World,
            "-password",password,"-public",Listed?"1":"0","-saveinterval",N(AutoSave),"-backups",N(Rolling),
            "-backupshort","7200","-backuplong","43200","-savedir",saveRoot,"-logFile","-"];
        if (Crossplay) args.Add("-crossplay");
        args.Add("-resetmodifiers");
        if (Preset.Length > 0) args.AddRange(["-preset", Preset]);
        foreach (var (k, v) in Modifiers) args.AddRange(["-modifier", k, v]);
        foreach (var (k, v) in Keys) args.AddRange(["-setkey", KeySpec.Canonical(k) + (v.Length > 0 ? " " + v : "")]);
        return args.ToArray();
    }

    public static Schedule PlanForInstallation(Profile current, string server, string steam) =>
        current.Server == server && current.Steam == steam ? current.Plan : current.Plan with { UpdateMode = Update.Manual };

    public static string[] InstallArgs(string folder) =>
        ["+force_install_dir", folder, "+login", "anonymous", "+app_update", "896660", "validate", "+quit"];
    public static bool Installed(string s) => s.Contains("Success! App '896660'") &&
        (s.Contains("fully installed") || s.Contains("already up to date"));
    public static bool MissingInstallConfiguration(string line) =>
        line.Contains("Failed to install app '896660' (Missing configuration)", StringComparison.OrdinalIgnoreCase);
}

public static class Safety
{
    public static void Name(string name) => CheckLeaf(name, 200);
    internal static void FileName(string name) => CheckLeaf(name, 255);
    static void CheckLeaf(string name, int maximum)
    {
        if (string.IsNullOrWhiteSpace(name) || name.Length > maximum || name.Trim() != name ||
            name.EndsWith('.') || name.StartsWith('.') || name.Any(c => char.IsControl(c) || "<>:\"/\\|?*".Contains(c)) ||
            Regex.IsMatch(name.Split('.')[0].TrimEnd(), @"^(CON|PRN|AUX|NUL|COM[0-9¹²³]|LPT[0-9¹²³]|CONIN\$|CONOUT\$)$",
                RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
            throw new UserError("Choose a valid Windows world name without path separators, device names or trailing dots.");
    }

    public static void Local(string path)
    {
        if (!Path.IsPathFullyQualified(path) || (OperatingSystem.IsWindows() &&
            (path.StartsWith('\\') || path.StartsWith('/') || path.AsSpan(2).Contains(':') ||
             new DriveInfo(Path.GetPathRoot(path)!).DriveType != DriveType.Fixed)))
            throw new UserError("Choose a local folder on a fixed drive. Copy network files locally before use.");
        for (string? p = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path)); p != null; p = Path.GetDirectoryName(p))
        {
            try
            {
                if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                    throw new UserError("Links and junctions are not allowed. Choose the original local folder.");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }
    public static string Folder(string path)
    {
        Local(path);
        Directory.CreateDirectory(path);
        Local(path);
        return path;
    }
    public static void Space(string path, long bytes)
    {
        if (bytes < 0 || new DriveInfo(Path.GetPathRoot(path)!).AvailableFreeSpace - 4L * 1024 * 1024 < bytes)
            throw new UserError("Not enough free space. Preserve your files and retry on a drive with more space.");
    }
    public static void Regular(string file)
    {
        Local(file);
        if ((File.GetAttributes(file) & (FileAttributes.Directory | FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
            throw new UserError("Expected a regular file.");
    }
    public static void Program(string path, string file)
    {
        Local(path);
        if (!Path.GetFileName(path).Equals(file, StringComparison.OrdinalIgnoreCase) || !File.Exists(path))
            throw new UserError($"Select a trusted, installed copy of {file} on a local disk.");
        Regular(path);
        if (Path.GetDirectoryName(path) == Path.GetPathRoot(path)) throw new UserError("Use a dedicated installation folder.");
    }
    public static void Write(string path, byte[] bytes, bool replace = true)
    {
        Local(path);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        using (var s = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        {
            s.Write(bytes);
            s.Flush(true);
        }
        File.Move(temp, path, replace);
    }
}
