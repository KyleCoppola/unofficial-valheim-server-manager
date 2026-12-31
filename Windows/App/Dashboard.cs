using Forms = System.Windows.Forms;
using System.Windows.Controls.Primitives;

namespace UVSM;

internal sealed partial class Dashboard
{
    public readonly Window Window = WindowFor(Title, 1110, 805);
    readonly Server server;
    readonly Forms.NotifyIcon tray;
    readonly Forms.ToolStripMenuItem trayAction = new("Start server");
    readonly Forms.ToolStripMenuItem trayInfo = new("Stopped") { Enabled = false };
    readonly TextBlock name = Text("", 15, "Text", true), world = Note(""), status = Text("", 15, "Text", true), message = Note(""),
        badge = Text("●", 15), count = Heading("0"), memory = Heading("—"), worldMetric = Heading("—"), code = Heading("—"),
        address = Text("—", 16), players = Text(), schedule = Text(), limit = Note(""), connectHint = Note("");
    readonly Button toggle, backup, copyCode, copyAddress;
    readonly ContentControl pane = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    readonly List<Button> links = [];
    readonly TextBox console = new()
    {
        IsReadOnly = true,
        AcceptsReturn = true,
        FontFamily = new FontFamily("Consolas"),
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto
    };
    readonly TextBox filter = Field("", 200);
    readonly CheckBox follow = Check("Follow output", true);
    readonly Border consolePanel;
    StackPanel history = Col();
    UIElement? overview;
    readonly List<UIElement> stoppedOnly = [];
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    bool dirty, building, quitting, prompting;
    int page = -1;
    string[] navLabels = ["Overview", "World & Backups", "Settings"];
    string[] navIcons = ["\uECA5", "\uE774", "\uE713"];
    bool Configured => server.Profile != null;
    Profile P => server.Profile!;

    public Dashboard(EventWaitHandle show, LocalData data)
    {
        server = new Server(data);
        Window.MinWidth = Math.Min(880, SystemParameters.WorkArea.Width);
        foreach (var label in new[] { name, world, message })
        {
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            label.MaxHeight = Math.Ceiling(label.FontSize * 2.9);
            label.SetBinding(FrameworkElement.ToolTipProperty, new System.Windows.Data.Binding("Text") { Source = label });
        }
        worldMetric.SetBinding(FrameworkElement.ToolTipProperty, new System.Windows.Data.Binding("Text") { Source = worldMetric });
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Show Command Center", null, (_, _) => Show());
        menu.Items.Add(trayInfo);
        menu.Items.Add(trayAction);
        menu.Items.Add("Quit Command Center", null, (_, _) => Quit());
        trayAction.Click += (_, _) => Toggle();
        tray = new Forms.NotifyIcon
        {
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!),
            Text = Title,
            Visible = true,
            ContextMenuStrip = menu
        };
        tray.DoubleClick += (_, _) => Show();
        Window.Closed += (_, _) => { timer.Stop(); tray.Visible = false; tray.Dispose(); Application.Current.Shutdown(); };
        Window.Closing += (_, e) =>
        {
            if (quitting) return;
            if (!server.Stopped || prompting)
            {
                e.Cancel = true;
                if (!prompting) { Window.Hide(); Notify("Running in the system tray. Reopen UVSM to manage or stop your server."); }
            }
            else if (!Leave()) e.Cancel = true;
        };
        Window.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.F1) { Help(Window); e.Handled = true; }
            if (e.Key == Key.L && Keyboard.Modifiers == (ModifierKeys.Control | ModifierKeys.Shift)) { ConsoleToggle(); e.Handled = true; }
            if (e.Key == Key.S && Keyboard.Modifiers == ModifierKeys.Control && page == 2) { SaveEdits(); e.Handled = true; }
        };

        toggle = Btn("Start server", Toggle, true);
        backup = Btn("Back up now", async () => await server.Backup());
        copyCode = Btn("Copy", () => Clipboard.SetText(server.Session.Code));
        copyAddress = Btn("Copy", () => Clipboard.SetText(server.Session.Address));
        AutomationProperties.SetName(copyCode, "Copy join code");
        AutomationProperties.SetName(copyAddress, "Copy public address");
        var logo = new Image { Source = Mark, Width = 40, Height = 40, Margin = new Thickness(0, 0, 10, 0) };
        RenderOptions.SetBitmapScalingMode(logo, BitmapScalingMode.HighQuality);
        var side = Col(Pad(Stack(true, logo,
            Col(Text("UVSM", 19, "Text", true), Note("Windows QA 3"))), 8, 16));
        for (int i = 0; i < 3; i++)
        {
            int index = i;
            var b = Btn(navLabels[i], () => Go(index));
            b.Content = IconLabel(navIcons[i], navLabels[i]);
            b.HorizontalContentAlignment = HorizontalAlignment.Left;
            b.BorderThickness = new Thickness(0);
            b.Padding = new Thickness(12, 10, 10, 10);
            b.Margin = new Thickness(0, 2, 0, 2);
            links.Add(b); side.Children.Add(b);
        }
        var left = Pad(Frame(side, new Border(), Col(Btn("UVSM Help   F1", () => Help(Window)),
            Pad(Col(name, world), 7, 14))), 12, 8, "Side");
        left.Width = 211;
        var line = Pair(Col(status, message), Wrap(Btn("Console", ConsoleToggle), toggle));
        var top = Pad(line, 21, 12, "Card");
        DockPanel.SetDock(badge, Dock.Left);
        badge.Margin = new Thickness(0, 0, 11, 0);
        line.Children.Insert(0, badge);
        filter.TextChanged += (_, _) => Refilter();
        AutomationProperties.SetName(filter, "Filter console output");
        AutomationProperties.SetName(console, "Server console");
        follow.Checked += (_, _) => console.ScrollToEnd();
        consolePanel = Pad(Frame(Wrap(Pad(Text("Console", 14, "Text", true), 6, 5), filter, follow, Btn("Hide", ConsoleToggle)), console), 16, 8, "Card");
        Window.SizeChanged += (_, _) =>
        {
            consolePanel.Height = Math.Clamp(Window.ActualHeight - 460, 108, 207);
            filter.Width = Window.ActualWidth < 920 ? 150 : 200;
        };
        consolePanel.Visibility = Visibility.Collapsed;
        var root = new DockPanel();
        root.Children.Add(left);
        root.Children.Add(Frame(top, pane, consolePanel));
        Window.Content = root;
        server.Joined += () => System.Media.SystemSounds.Asterisk.Play();
        server.Warn += Notify;
        server.Output += s =>
        {
            if (!consolePanel.IsVisible || !s.Contains(filter.Text, StringComparison.OrdinalIgnoreCase)) return;
            if (console.LineCount > 500 || console.Text.Length > 256000) Refilter();
            else console.AppendText(s + Environment.NewLine);
            if (follow.IsChecked == true) console.ScrollToEnd();
        };
        server.HistoryChanged += () => { if (page == 1) LoadHistory(); };
        server.Changed += Refresh;
        timer.Tick += async (_, _) =>
        {
            if (show.WaitOne(0)) Show();
            try { await server.Tick(); }
            catch (Exception e) { server.Say(Server.Explain(e)); }
        };
        if (Configured) Go(0); else Setup();
        timer.Start();
        Refresh();
    }

    void Show() { Window.Show(); Window.WindowState = WindowState.Normal; Window.Activate(); }
    void Notify(string text) => tray.ShowBalloonTip(4000, "UVSM", text, Forms.ToolTipIcon.Info);
    void Quit()
    {
        Show();
        if (!server.Stopped) { server.Say("Stop the server and wait before quitting. Close the window to keep it running in the tray."); return; }
        if (!Leave()) return;
        quitting = true; Window.Close();
    }
    void ConsoleToggle()
    {
        consolePanel.Visibility = consolePanel.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        Refilter();
    }
    void Refilter()
    {
        var lines = server.Log.Where(s => s.Contains(filter.Text, StringComparison.OrdinalIgnoreCase));
        console.Text = string.Concat(lines.Select(s => s + Environment.NewLine));
        if (follow.IsChecked == true) console.ScrollToEnd();
    }
    bool Ask(string s)
    {
        if (prompting) return false;
        prompting = true;
        try { return Confirm(Window, s); }
        finally { prompting = false; }
    }
    bool Leave()
    {
        if (!dirty) return true;
        if (!Ask("Discard your unsaved settings? Cancel to keep editing.")) return false;
        dirty = false; return true;
    }
    async void Toggle()
    {
        if (server.Busy || !Configured || page < 0) return;
        if (!server.Running && dirty) { server.Say("Save your changes before starting the server."); return; }
        if (server.Running && server.Session.Count > 0 && !Ask("Stop the server and disconnect online players?")) return;
        await server.Toggle();
    }
    void Go(int target, int selected = 0)
    {
        if (!Configured || server.Busy && page < 0 || !Leave()) return;
        if (page == 2 && target != 2)
        {
            RefreshSettings = () => { };
            SaveEdits = () => { };
            links[2].Content = IconLabel(navIcons[2], navLabels[2]);
        }
        stoppedOnly.Clear();
        page = target;
        pane.Content = target switch { 0 => overview ??= Overview(), 1 => Backups(), _ => Settings(selected) };
        Refresh();
    }

    void Refresh()
    {
        for (int i = 0; i < links.Count; i++)
        {
            links[i].Background = i == page ? Ink("Selected") : Brushes.Transparent;
            links[i].IsEnabled = Configured && !(page < 0 && server.Busy);
        }
        name.Text = Configured ? P.Name : "Set up a server";
        world.Text = Configured ? P.World : "Personal use only";
        status.Text = server.Status;
        message.Text = server.Notice.Length > 0 ? server.Notice : Configured ? "Manage your dedicated server." : "Choose an installation to begin.";
        badge.Foreground = server.Busy ? Ink("Warn") : server.Running ? Brushes.SeaGreen : Ink("Sub");
        toggle.Content = trayAction.Text = server.Running ? "Stop server" : "Start server";
        AutomationProperties.SetName(toggle, trayAction.Text);
        toggle.IsEnabled = trayAction.Enabled = Configured && page >= 0 && !server.Busy;
        backup.IsEnabled = Configured && !server.Busy;
        foreach (var item in stoppedOnly) item.IsEnabled = server.Stopped;
        trayInfo.Text = status.Text + (server.Session.Code.Length > 0 ? " · Join " + server.Session.Code : "");
        if (!Configured) return;
        worldMetric.Text = P.World;
        count.Text = server.Session.Count.ToString();
        memory.Text = server.Memory;
        code.Text = server.Session.Code.Length > 0 ? server.Session.Code : "—";
        address.Text = server.Session.Address.Length > 0 ? server.Session.Address : "—";
        copyCode.IsEnabled = server.Session.Code.Length > 0;
        copyAddress.IsEnabled = server.Session.Address.Length > 0;
        players.Text = server.Session.Names.Length == 0 ?
            (server.Session.Count == 0 ? "Nobody is in the world." : "Names appear after characters load in.") : string.Join("    •    ", server.Session.Names);
        schedule.Text = server.Next;
        limit.Text = server.Limit;
        connectHint.Text = !server.Running ? "Start the server to get connection details." :
            P.Crossplay ? "Share the join code privately. Crossplay does not support LAN connections." : "Steam mode · use your server address and game port.";
        if (page == 2) RefreshSettings();
    }

    static Border Metric(string title, TextBlock label)
    {
        var b = Box(Note(title), label); b.Margin = new Thickness(0, 8, 9, 8);
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        label.TextWrapping = TextWrapping.NoWrap;
        return b;
    }
    UIElement Overview()
    {
        var metrics = new UniformGrid { Columns = 3 };
        metrics.Children.Add(Metric("World", worldMetric));
        metrics.Children.Add(Metric("Players online", count));
        metrics.Children.Add(Metric("Memory", memory));
        code.FontFamily = address.FontFamily = new FontFamily("Consolas");
        return Scroll(Pad(Col(Pair(Col(Heading("Your server at a glance"), Note("Connection details, players and the next scheduled task.")), backup),
            metrics, Card("Connect", Pair(Text("Join code"), Stack(true, Pad(code, 10, 0), copyCode)),
                new Separator(), Pair(Text("Public address"), Stack(true, Pad(address, 10, 0), copyAddress)), connectHint),
            Card("Connected characters", players), Card("Maintenance", schedule, limit,
                Note("Close the window to keep monitoring in the Windows tray while you stay logged in."),
                Wrap(Btn("Manage automation", () => Go(2, 2)), Btn("View backups", () => Go(1))))), 24, 20));
    }

    UIElement Backups()
    {
        history = Col();
        var change = Wrap(Btn("Import world copy…", () => Setup(true)), Btn("Create or switch world…", () => Setup()));
        stoppedOnly.Add(change);
        LoadHistory();
        return Scroll(Pad(Col(Heading("World & Backups"),
            Card("Current world", Heading(P.World), Note("Stop the server before switching, importing or restoring a world."),
                Wrap(Btn("World files", () => Open(server.Store.Live))), change),
            Pair(Col(Text("Backup history", 17, "Text", true), Note("Snapshots keep players online. Verified duplicates are skipped.")),
                Wrap(Btn("Show folder", () => Open(server.Store.Backups)), Btn("Back up now", async () => await server.Backup()))),
            history, Wrap(Btn("Backup settings", () => Go(2, 2)), Btn("Recovery files", () => Open(Path.Combine(server.Root, "recovery"))))), 24, 20));
    }

    void LoadHistory()
    {
        stoppedOnly.RemoveAll(x => x is Button);
        history.Children.Clear();
        var records = server.Store.List(P.World);
        if (records.Length == 0) history.Children.Add(Box(Note("No snapshots for this world yet. Use Back up now after its first save.")));
        foreach (var item in records)
        {
            var restore = Btn("Restore…", async () =>
            {
                server.RequireStopped();
                if (!Ask($"Replace one world, {P.World}, in {server.Store.Live} with the snapshot from {item.Created.LocalDateTime:g}?\n\nThe current world will be backed up first. Previous files remain in {server.Root}\\recovery. Cancel to keep the current version.")) return;
                server.RequireStopped();
                await server.Run("Restoring", async () =>
                {
                    await Task.Run(() => server.Store.Restore(P.World, item));
                    server.Say("Restore verified. Previous files are in recovery.");
                    LoadHistory();
                });
            });
            stoppedOnly.Add(restore); restore.IsEnabled = server.Stopped;
            history.Children.Add(Box(Pair(Col(Text(item.Created.LocalDateTime.ToString("f"), 14, "Text", true),
                Note($"{item.Bytes / 1048576.0:N2} MB   ·   {item.Hash[..12]}   {item.Tag}")), restore)));
        }
    }
}
