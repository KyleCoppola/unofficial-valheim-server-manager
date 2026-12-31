global using System.Windows;
global using System.Windows.Automation;
global using System.Windows.Controls;
global using System.Windows.Input;
global using System.Windows.Media;
global using System.Windows.Media.Imaging;
global using System.Windows.Threading;
global using static UVSM.Views;
using System.Reflection;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace UVSM;

internal static class Views
{
    public const string Title = "Unofficial Valheim Server Manager";
    public const string Issues = "https://github.com/KyleCoppola/unofficial-valheim-server-manager/issues";
    public static Brush Ink(string name) => (Brush)Application.Current.Resources[name];
    public static ImageSource Mark { get; } = BitmapDecoder.Create(new Uri("pack://application:,,,/UVSM;component/UVSM.ico"),
        BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames.MaxBy(f => f.PixelWidth)!;
    public static Window WindowFor(string title, double w, double h)
    {
        var area = SystemParameters.WorkArea;
        return new Window
        {
            Title = title,
            Icon = Mark,
            Width = Math.Min(area.Width, w),
            Height = Math.Min(area.Height, h),
            MinWidth = Math.Min(area.Width, Math.Min(w, 680)),
            MinHeight = Math.Min(area.Height, 450),
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = 14,
            Background = Ink("Canvas"),
            Foreground = Ink("Text"),
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            UseLayoutRounding = true
        };
    }
    public static TextBlock Text(string value = "", double size = 14, string color = "Text", bool bold = false)
        => new()
        {
            Text = value,
            FontSize = size,
            Foreground = Ink(color),
            FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 2, 0, 2)
        };
    public static TextBlock Note(string s) => Text(s, 13, "Sub");
    public static TextBlock Heading(string s) => Text(s, 23, "Text", true);
    public static FrameworkElement IconLabel(string glyph, string title)
    {
        var icon = Text(glyph, 16);
        icon.FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        icon.Margin = new Thickness(0, 0, 11, 0);
        return Stack(true, icon, Text(title, 14, "Text", true));
    }
    public static StackPanel Stack(bool horizontal, params UIElement[] children)
    {
        var panel = new StackPanel { Orientation = horizontal ? Orientation.Horizontal : Orientation.Vertical };
        foreach (var child in children) panel.Children.Add(child);
        return panel;
    }
    public static StackPanel Col(params UIElement[] children) => Stack(false, children);
    public static WrapPanel Wrap(params UIElement[] children)
    {
        var panel = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
        foreach (var child in children) panel.Children.Add(child);
        return panel;
    }
    public static DockPanel Pair(UIElement left, UIElement right)
    {
        var p = new DockPanel();
        DockPanel.SetDock(right, Dock.Right);
        p.Children.Add(right); p.Children.Add(left);
        return p;
    }
    public static DockPanel Frame(UIElement? top, UIElement content, UIElement? bottom = null)
    {
        var panel = new DockPanel();
        if (top != null) { DockPanel.SetDock(top, Dock.Top); panel.Children.Add(top); }
        if (bottom != null) { DockPanel.SetDock(bottom, Dock.Bottom); panel.Children.Add(bottom); }
        panel.Children.Add(content);
        return panel;
    }
    public static Border Pad(UIElement child, double x = 20, double y = 14, string? color = null) =>
        new() { Child = child, Padding = new Thickness(x, y, x, y), Background = color == null ? null : Ink(color) };
    public static ScrollViewer Scroll(UIElement content) => new()
    {
        Content = content,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
    };
    public static Border Box(params UIElement[] children)
    {
        var b = Pad(Col(children), 17, 14, "Card");
        b.BorderThickness = new Thickness(1); b.BorderBrush = Ink("Line"); b.CornerRadius = new CornerRadius(11);
        b.Margin = new Thickness(0, 7, 0, 7);
        return b;
    }
    public static Border Card(string title, params UIElement[] children)
    {
        var header = Text(title, 15, "Text", true); header.Margin = new Thickness(0, 0, 0, 7);
        return Box([header, .. children]);
    }
    public static Button Btn(string title, Action act, bool primary = false)
    {
        var b = new Button { Content = title, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(b, title);
        if (primary) { b.Background = Ink("Blue"); b.Foreground = Brushes.White; b.BorderBrush = Ink("Blue"); }
        b.Click += (_, _) => act();
        return b;
    }
    public static TextBox Field(string s = "", double width = 220)
        => new() { Text = s, Width = width, VerticalAlignment = VerticalAlignment.Center };
    public static CheckBox Check(string title, bool value = false)
    {
        var check = new CheckBox { Content = Text(title), IsChecked = value };
        AutomationProperties.SetName(check, title);
        return check;
    }
    public static ComboBox Choice(string[] items, int index)
        => new() { ItemsSource = items, SelectedIndex = index, MinWidth = 180, VerticalAlignment = VerticalAlignment.Center };
    public static DockPanel Row(string title, FrameworkElement editor, string? hint = null)
    {
        AutomationProperties.SetName(editor, title);
        return Pair(hint == null ? Text(title) : Col(Text(title), Note(hint)), editor);
    }
    public static bool Confirm(Window owner, string body) =>
        MessageBox.Show(owner, body, Title, MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel) == MessageBoxResult.OK;
    public static void Open(string path)
    {
        if (!path.StartsWith("https://", StringComparison.Ordinal))
        {
            Safety.Local(path);
            if (!Directory.Exists(path)) throw new UserError("Folder unavailable.");
        }
        Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
    }
    public static string? PickExe(Window w, string file)
    {
        var dialog = new OpenFileDialog { Title = "Choose " + file, Filter = $"{file}|{file}", CheckFileExists = true };
        if (dialog.ShowDialog(w) != true) return null;
        Safety.Program(dialog.FileName, file);
        return dialog.FileName;
    }
    public static string? PickWorld(Window w)
    {
        var d = new OpenFolderDialog { Title = "Select one world folder or a folder containing one .db and .fwl pair" };
        return d.ShowDialog(w) == true ? d.FolderName : null;
    }
    public static int Number(TextBox t, string label) => int.TryParse(t.Text, out var v) ? v : throw new UserError("Enter a whole number for " + label + ".");
    public static void ShowError(Window w, Exception e) => MessageBox.Show(w, Server.Explain(e), Title, MessageBoxButton.OK, MessageBoxImage.Warning);

    public static bool Terms(string[] documents, bool required, Window? owner = null)
    {
        var w = WindowFor(Title, 790, 745);
        if (owner != null) w.Owner = owner;
        var tabs = new TabControl { Margin = new Thickness(0, 12, 0, 12), Background = Ink("Card") };
        string[] labels = ["License", "Use terms", "Privacy & third parties"];
        for (int i = 0; i < documents.Length; i++)
            tabs.Items.Add(new TabItem
            {
                Header = labels[i],
                Padding = new Thickness(13, 6, 13, 6),
                Content = new TextBox
                {
                    Text = documents[i],
                    TextWrapping = TextWrapping.Wrap,
                    IsReadOnly = true,
                    AcceptsReturn = true,
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                    BorderThickness = new Thickness(0),
                    Padding = new Thickness(16)
                }
            });
        var top = Col(Heading(Title), Note("Independent community software  ·  Windows QA 3  ·  No endorsement by Iron Gate, Coffee Stain, Valve or Microsoft."));
        var agree = Check("I have had the opportunity to review all three documents. I agree to the license and use terms.");
        var accept = Btn("Accept and continue", () => w.DialogResult = true, true);
        accept.IsEnabled = false; agree.Checked += (_, _) => accept.IsEnabled = true; agree.Unchecked += (_, _) => accept.IsEnabled = false;
        var cancel = Btn(required ? "Decline and quit" : "Close", () => w.DialogResult = false);
        cancel.HorizontalAlignment = HorizontalAlignment.Left;
        cancel.IsCancel = true;
        var footer = required ? Col(Text("Personal, noncommercial use only. No business hosting. Keep independent backups. Review provider terms before enabling automation."),
            agree, Note("Acceptance is recorded locally for this version. Declining exits the app."), Pair(cancel, accept)) : Col(cancel);
        w.Content = Pad(Frame(top, tabs, footer), 22, 22);
        return w.ShowDialog() == true;
    }

    public static void Help(Window owner)
    {
        var w = WindowFor("UVSM Help", 720, 690);
        w.Owner = owner;
        var text = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "README.md"));
        var content = Col();
        foreach (var line in text.Split('\n'))
        {
            if (line.StartsWith("# ")) content.Children.Add(Heading(line[2..].TrimEnd()));
            else if (line.StartsWith("## ")) content.Children.Add(Text(line[3..].TrimEnd(), 17, "Blue", true));
            else content.Children.Add(Text(line.TrimEnd(), 14));
        }
        w.Content = Frame(null, Scroll(Pad(content)), Pad(Wrap(Btn("GitHub Issues", () => Open(Issues)), Btn("Close", w.Close))));
        w.ShowDialog();
    }
}

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--guard") return CpuLease.Watch(args[1]);
        if (args.Length != 0) return 2;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        try
        {
            app.Resources = new ResourceDictionary { Source = new Uri("pack://application:,,,/Theme.xaml") };
            var data = new LocalData(Safety.Folder(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Unofficial Valheim Server Manager", "Windows QA")));
            var lockPath = Path.Combine(data.Root, "manager.lock");
            Safety.Local(lockPath);
            FileStream held;
            try { held = new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
            catch (IOException)
            {
                using var signal = EventWaitHandle.OpenExisting(@"Local\UVSM-QA-Show");
                signal.Set(); return 0;
            }
            using var single = held;
            using var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\UVSM-QA-Show");
            var docs = LocalData.Documents();
            var digest = LocalData.Digest(docs);
            if (!data.Accepted(digest))
            {
                if (!Terms(docs, true)) return 0;
                data.Accept(digest);
            }
            var manager = new Dashboard(show, data);
            app.MainWindow = manager.Window;
            app.DispatcherUnhandledException += (_, e) => { e.Handled = true; ShowError(manager.Window, e.Exception); };
            return app.Run(manager.Window);
        }
        catch (Exception e)
        {
            MessageBox.Show(Server.Explain(e), Title, MessageBoxButton.OK, MessageBoxImage.Error);
            return 1;
        }
    }
}
