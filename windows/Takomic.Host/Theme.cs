using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;

namespace Takomic.Host;

/// <summary>The iOS app's look: indigo night, kinari (unbleached) text, vermilion and gold accents.</summary>
internal static class Theme
{
    public static readonly Color Indigo = Color.FromArgb(14, 20, 41);
    public static readonly Color Card = Color.FromArgb(24, 32, 60);
    public static readonly Color CardEdge = Color.FromArgb(44, 54, 88);
    public static readonly Color Kinari = Color.FromArgb(247, 240, 222);
    public static readonly Color KinariDim = Color.FromArgb(178, 174, 166);
    public static readonly Color Vermilion = Color.FromArgb(232, 87, 56);
    public static readonly Color Gold = Color.FromArgb(224, 184, 112);
    public static readonly Color Idle = Color.FromArgb(120, 128, 150);

    private static readonly string[] MinchoFamilies = { "Yu Mincho", "游明朝", "MS Mincho", "Georgia" };

    private static readonly Lazy<string> Mincho = new(() => Pick(MinchoFamilies));

    public static Font Heading(float size) => new(Mincho.Value, size, FontStyle.Bold);

    public static Font Body(float size, FontStyle style = FontStyle.Regular) => new("Yu Gothic UI", size, style);

    private static string Pick(string[] families)
    {
        var installed = FontFamily.Families.Select(f => f.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return families.FirstOrDefault(installed.Contains) ?? "Segoe UI";
    }

    /// <summary>A flat button in the theme. Primary = vermilion, otherwise outlined in gold.</summary>
    public static Button Button(string text, bool primary)
    {
        var b = new Button
        {
            Text = text,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            FlatStyle = FlatStyle.Flat,
            BackColor = primary ? Vermilion : Card,
            ForeColor = Kinari,
            Font = Body(10.5f, primary ? FontStyle.Bold : FontStyle.Regular),
            Padding = new Padding(10, 5, 10, 5),
            Margin = new Padding(0, 6, 10, 0),
            Cursor = Cursors.Hand,
            UseVisualStyleBackColor = false,
        };
        b.FlatAppearance.BorderSize = primary ? 0 : 1;
        b.FlatAppearance.BorderColor = Gold;
        b.FlatAppearance.MouseOverBackColor = primary ? Color.FromArgb(244, 110, 80) : CardEdge;
        b.FlatAppearance.MouseDownBackColor = primary ? Color.FromArgb(200, 70, 44) : Indigo;
        return b;
    }

    public static Label Text(string text, float size = 10.5f, Color? color = null, FontStyle style = FontStyle.Regular) => new()
    {
        Text = text,
        AutoSize = true,
        ForeColor = color ?? Kinari,
        Font = Body(size, style),
        Margin = new Padding(0, 2, 0, 2),
        UseMnemonic = false,
    };

    public static LinkLabel Link(string text) => new()
    {
        Text = text,
        AutoSize = true,
        Font = Body(10f),
        LinkColor = Gold,
        ActiveLinkColor = Kinari,
        VisitedLinkColor = Gold,
        LinkBehavior = LinkBehavior.HoverUnderline,
        Margin = new Padding(0, 6, 14, 0),
        UseMnemonic = false,
    };

    public static GraphicsPath Rounded(RectangleF r, float radius)
    {
        var p = new GraphicsPath();
        var d = radius * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    /// <summary>Indigo title bar (Windows 11; dark title bar on Windows 10). Best effort.</summary>
    public static void TitleBar(IntPtr hwnd)
    {
        try
        {
            var on = 1;
            DwmSetWindowAttribute(hwnd, 20, ref on, sizeof(int)); // DWMWA_USE_IMMERSIVE_DARK_MODE
            var caption = Indigo.R | (Indigo.G << 8) | (Indigo.B << 16);
            DwmSetWindowAttribute(hwnd, 35, ref caption, sizeof(int)); // DWMWA_CAPTION_COLOR
            var text = Kinari.R | (Kinari.G << 8) | (Kinari.B << 16);
            DwmSetWindowAttribute(hwnd, 36, ref text, sizeof(int)); // DWMWA_TEXT_COLOR
        }
        catch
        {
            // older Windows: keep the default title bar
        }
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}

/// <summary>A rounded card: a panel that lays its children out top to bottom.</summary>
internal sealed class CardPanel : FlowLayoutPanel
{
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public Color Edge { get; set; } = Theme.CardEdge;

    public CardPanel()
    {
        FlowDirection = FlowDirection.TopDown;
        WrapContents = false;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        BackColor = Theme.Card;
        Padding = new Padding(18, 14, 18, 16);
        Margin = new Padding(0, 0, 0, 12);
        DoubleBuffered = true;
        ResizeRedraw = true;
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        e.Graphics.Clear(Parent?.BackColor ?? Theme.Indigo);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        using var path = Theme.Rounded(r, 12 * DeviceDpi / 96f);
        using var fill = new SolidBrush(BackColor);
        using var pen = new Pen(Edge, Math.Max(1f, DeviceDpi / 96f));
        e.Graphics.FillPath(fill, path);
        e.Graphics.DrawPath(pen, path);
    }
}
