using System.Text.RegularExpressions;

namespace UVSM;

public sealed class Session
{
    readonly Dictionary<string, string> characters = [];
    public string[] Names => characters.Keys.ToArray();
    public string Code { get; private set; } = "";
    public string Address { get; private set; } = "";
    public int Count { get; private set; }
    public int Joins { get; private set; }
    public bool Connected { get; private set; }
    public bool Ready => loaded && registered;
    public bool Empty(long now) => Ready && Count == 0 && now >= Math.Max(joinUntil, recoveryUntil);
    public bool CanLimit(long now) => Empty(now) && now >= saveUntil && idleSince.HasValue && now - idleSince >= 15000;
    bool loaded, registered;
    long? idleSince;
    long joinUntil, recoveryUntil, saveUntil;

    public static string Filter(string line, string secret)
    {
        if (line.Length > 8192 || Regex.IsMatch(line, @"(?i)-password\b|\+login\b|\b(password|access_token|refresh_token|authorization|api[_-]?key|token|passwd)\s*[:=]"))
            return "[private or oversized line omitted]";
        return secret.Length > 0 ? line.Replace(secret, "[redacted]") : line;
    }

    public void Tick(long now)
    {
        if (Empty(now) && now >= saveUntil) idleSince ??= now;
        else idleSince = null;
    }

    public void Read(string line, long now)
    {
        bool Has(string s) => line.Contains(s, StringComparison.OrdinalIgnoreCase);
        if (Has("Steam manager on destroy") || Has("Unregister PlayFab server"))
        {
            registered = loaded = Connected = false; Code = Address = ""; characters.Clear(); Count = 0;
            joinUntil = recoveryUntil = saveUntil = 0; idleSince = null;
            return;
        }
        if (Has("ZDOMan.LoadChunks done") || Has("Loading: Done. Total seconds sinze ZNet start:")) loaded = true;
        if (Has("is active with") || Has("Opened Steam server")) registered = true;
        if (Has("Game server connected") || registered) Connected = true;
        if (Has("PlayFab network error") || Has("Game server disconnected"))
        {
            recoveryUntil = now + 60000;
            if (Has("Game server disconnected")) { registered = Connected = false; Code = Address = ""; }
        }
        if (Has("PlayFab listen socket child connected") || Has("Got handshake from client") ||
            Has("Player joined server") || Has("Server: New peer connected")) joinUntil = now + 120000;
        if (Has("PrepareSave:") || Has("Save World Thread Started") || Has("Sending message to save player profiles")) saveUntil = now + 300000;
        if (Has("World save (5/5) done") || Has("world saved")) saveUntil = 0;
        Match Find(string p) => Regex.Match(line, p, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        if (Find(@"join code (\d+)") is { Success: true } code) Code = code.Groups[1].Value;
        if (Find(@"(?:and|with) IP ([0-9.]+:\d+)") is { Success: true } ad) Address = ad.Groups[1].Value;
        if (!Has("peer disconnected") && !Has("player connection lost") &&
            Find(@"(?:active with|now) (\d+) player") is { Success: true } count && int.TryParse(count.Groups[1].Value, out var n))
        {
            Count = n;
            if (n == 0) characters.Clear();
        }
        if (Find(@"Got character ZDOID from (.+?) :\s*(\d+:\d+)?") is { Success: true } c)
        {
            var name = c.Groups[1].Value.Trim();
            var id = c.Groups[2].Value;
            if (!characters.TryGetValue(name, out var previous) || (previous.Length > 0 && id.Length > 0 && previous != id)) Joins++;
            characters[name] = id;
            if (Count <= characters.Count) joinUntil = 0;
        }
        if (Find(@"Destroying abandoned non persistent zdo (\d+:\d+) owner") is { Success: true } d)
        {
            var who = characters.FirstOrDefault(x => x.Value == d.Groups[1].Value).Key;
            if (who != null && characters.Remove(who)) Count = Math.Max(0, Count - 1);
        }
        Count = Math.Max(Count, characters.Count);
        Tick(now);
    }
}

public enum TaskKind { Update, Restart, Backup }
public record NextJob(TaskKind Kind, DateTime Due);

public sealed class Planner
{
    DateTime restart, update, backup;
    Schedule current;
    readonly HashSet<(NextJob, int)> announced = [];
    public Planner(Schedule plan, DateTime now)
    {
        current = plan;
        Restarted(now); Updated(now); BackedUp(now);
    }
    static DateTime Daily(TimeOnly time, DateTime now)
    {
        var today = now.Date.Add(time.ToTimeSpan());
        return today > now ? today : today.AddDays(1);
    }
    public void Restarted(DateTime now) => restart = current.RestartMode switch
    {
        Restart.Daily => Daily(current.RestartAt, now),
        Restart.SixHours => now.AddHours(6),
        _ => DateTime.MaxValue
    };
    public void Updated(DateTime now) => update = current.UpdateMode switch
    {
        Update.Daily => Daily(current.UpdateAt, now),
        Update.Manual => DateTime.MaxValue,
        _ => now.AddHours(6)
    };
    public void BackedUp(DateTime now) => backup = now.AddHours(current.Interval);
    public void Change(Schedule plan, DateTime now)
    {
        var old = current; current = plan;
        if (plan.Interval != old.Interval) BackedUp(now);
        if (old.RestartMode != plan.RestartMode || old.RestartAt != plan.RestartAt) Restarted(now);
        if (old.UpdateMode != plan.UpdateMode || old.UpdateAt != plan.UpdateAt) Updated(now);
    }
    public NextJob Next(bool empty)
    {
        NextJob next = new(TaskKind.Backup, backup);
        if (restart <= next.Due) next = new(TaskKind.Restart, restart);
        if (update <= next.Due && (current.UpdateMode != Update.IfEmpty || empty)) next = new(TaskKind.Update, update);
        return next;
    }
    public int? Warning(NextJob job, DateTime now, bool empty)
    {
        if (job.Kind == TaskKind.Backup || (empty && current.Quiet) || now >= job.Due) return null;
        var mins = (job.Due - now).TotalMinutes;
        foreach (var step in new[] { 1, 5, 15 })
            if (mins <= step) return announced.Add((job, step)) ? step : null;
        return null;
    }
}
