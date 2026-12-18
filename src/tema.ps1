#requires -Version 5.1
<#
  SunMoonDesk - tema visual (GDI+/WinForms puro, sem dependencias externas).
  Paleta azul-noite + sol + lua, controles desenhados (botoes, cartoes, campos, caixas de selecao,
  barra de progresso), cabecalho com icone + wordmark e barra de titulo escura (DWM).
  Carregado por comum.ps1 (". tema.ps1"). Os controles sao classes C# compiladas uma vez por processo.
#>
$Script:TemaIconePath = Join-Path $PSScriptRoot 'sunmoondesk.ico'

$Script:TemaCodigo = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class SmdTheme {
    public static readonly Color BgTop    = Color.FromArgb(16, 20, 52);
    public static readonly Color BgBottom = Color.FromArgb(44, 36, 112);
    public static readonly Color Surface  = Color.FromArgb(27, 31, 74);
    public static readonly Color Border   = Color.FromArgb(52, 57, 122);
    public static readonly Color Field    = Color.FromArgb(17, 20, 54);
    public static readonly Color Sun1     = Color.FromArgb(255, 196, 61);
    public static readonly Color Sun2     = Color.FromArgb(255, 122, 24);
    public static readonly Color SunText  = Color.FromArgb(26, 19, 51);
    public static readonly Color Moon     = Color.FromArgb(214, 222, 255);
    public static readonly Color Lilac    = Color.FromArgb(139, 147, 201);
    public static readonly Color Text     = Color.FromArgb(241, 243, 255);
    public static readonly Color Text2    = Color.FromArgb(174, 181, 224);
    public static readonly Color Err      = Color.FromArgb(255, 107, 107);
    public static readonly Color Ok       = Color.FromArgb(74, 222, 128);
    public static readonly Color Warn     = Color.FromArgb(251, 191, 36);
    public static string IconPath = null;

    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr hwnd, string app, string idlist);
    [DllImport("user32.dll")] static extern IntPtr GetWindowDC(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);

    public static void DpiAware() { try { SetProcessDPIAware(); } catch (Exception) { } }

    static int ColorRef(Color c) { return c.R | (c.G << 8) | (c.B << 16); }

    // Barra de titulo escura (Windows 10 1809+; no Windows 11 tambem a cor da barra). Ignora falhas.
    public static void DarkTitleBar(IntPtr h) {
        try {
            int one = 1;
            if (DwmSetWindowAttribute(h, 20, ref one, 4) != 0) DwmSetWindowAttribute(h, 19, ref one, 4);
            int cap = ColorRef(BgTop); DwmSetWindowAttribute(h, 35, ref cap, 4);
            int txt = ColorRef(Text); DwmSetWindowAttribute(h, 36, ref txt, 4);
        } catch (Exception) { }
    }

    public static void DarkScroll(IntPtr h) { try { SetWindowTheme(h, "DarkMode_Explorer", null); } catch (Exception) { } }

    public static GraphicsPath Round(RectangleF r, float rad) {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Max(1f, rad * 2f);
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    public static Color Mix(Color c, int delta) {
        return Color.FromArgb(c.A, Math.Max(0, Math.Min(255, c.R + delta)), Math.Max(0, Math.Min(255, c.G + delta)), Math.Max(0, Math.Min(255, c.B + delta)));
    }

    static Bitmap _logo;
    public static Bitmap Logo() {
        if (_logo != null) return _logo;
        try {
            if (IconPath != null && System.IO.File.Exists(IconPath)) {
                // le a imagem PNG de ate 128 px direto do .ico (o Icon.ToBitmap do .NET falha com PNG grande)
                byte[] d = System.IO.File.ReadAllBytes(IconPath);
                int n = BitConverter.ToUInt16(d, 4), best = -1, bestW = 0;
                for (int k = 0; k < n; k++) {
                    int o = 6 + 16 * k;
                    int w = d[o] == 0 ? 256 : d[o];
                    int off = (int)BitConverter.ToUInt32(d, o + 12);
                    if (w <= 128 && w > bestW && d[off] == 0x89 && d[off + 1] == 0x50) { best = k; bestW = w; }
                }
                if (best >= 0) {
                    int o2 = 6 + 16 * best;
                    int size = (int)BitConverter.ToUInt32(d, o2 + 8), off2 = (int)BitConverter.ToUInt32(d, o2 + 12);
                    using (System.IO.MemoryStream ms = new System.IO.MemoryStream(d, off2, size))
                    using (Bitmap raw = new Bitmap(ms)) { _logo = new Bitmap(raw); }
                } else {
                    using (Icon ic = new Icon(IconPath, 64, 64)) { _logo = ic.ToBitmap(); }
                }
            }
        } catch (Exception) { }
        return _logo;
    }

    // Borda de 1 px de campos com BorderStyle.FixedSingle (area nao cliente). hdc = Zero: pega o DC da janela.
    public static void PaintBorder(Control c, IntPtr hdc, bool focus) {
        bool own = false;
        try {
            if (!c.IsHandleCreated || c.Width < 3 || c.Height < 3) return;
            if (hdc == IntPtr.Zero) { hdc = GetWindowDC(c.Handle); own = true; }
            using (Graphics g = Graphics.FromHdc(hdc)) {
                using (Pen p = new Pen(focus ? Moon : Border)) { g.DrawRectangle(p, 0, 0, c.Width - 1, c.Height - 1); }
            }
        } catch (Exception) {
        } finally { if (own && hdc != IntPtr.Zero) ReleaseDC(c.Handle, hdc); }
    }
}

public class SmdForm : Form {
    public SmdForm() {
        AutoScaleDimensions = new SizeF(96F, 96F);
        AutoScaleMode = AutoScaleMode.Dpi;
        Font = new Font("Segoe UI", 10f);
        BackColor = SmdTheme.BgBottom;
        ForeColor = SmdTheme.Text;
        DoubleBuffered = true;
        try { if (SmdTheme.IconPath != null && System.IO.File.Exists(SmdTheme.IconPath)) Icon = new Icon(SmdTheme.IconPath); } catch (Exception) { }
    }
    protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); SmdTheme.DarkTitleBar(Handle); }
    protected override void OnPaintBackground(PaintEventArgs e) {
        Rectangle r = ClientRectangle;
        if (r.Width <= 0 || r.Height <= 0) return;
        Rectangle rr = new Rectangle(r.X, r.Y - 1, r.Width, r.Height + 2);
        using (LinearGradientBrush b = new LinearGradientBrush(rr, SmdTheme.BgTop, SmdTheme.BgBottom, 90f)) { e.Graphics.FillRectangle(b, rr); }
    }
}

public class SmdButton : Button {
    public string Kind = "secondary";   // primary | secondary | danger
    bool hot, down;
    public SmdButton() {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
        FlatStyle = FlatStyle.Flat;
        Cursor = Cursors.Hand;
        Font = new Font("Segoe UI Semibold", 10f);
        UseVisualStyleBackColor = false;
    }
    protected override void OnMouseEnter(EventArgs e) { hot = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hot = false; down = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); Invalidate(); }

    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        base.OnPaintBackground(e);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float sc = g.DpiX / 96f;
        RectangleF r = new RectangleF(1f, 1f, Width - 2f, Height - 2f);
        float rad = Math.Min(9f * sc, r.Height / 2f);
        bool primary = (Kind == "primary" || Kind == "danger");
        Color txt;
        using (GraphicsPath path = SmdTheme.Round(r, rad)) {
            if (!Enabled) {
                using (SolidBrush b = new SolidBrush(Color.FromArgb(40, SmdTheme.Lilac))) { g.FillPath(b, path); }
                using (Pen p = new Pen(Color.FromArgb(90, SmdTheme.Border), 1f)) { g.DrawPath(p, path); }
                txt = Color.FromArgb(130, SmdTheme.Text2);
            } else if (primary) {
                Color c1 = (Kind == "danger") ? SmdTheme.Err : SmdTheme.Sun1;
                Color c2 = (Kind == "danger") ? Color.FromArgb(226, 70, 78) : SmdTheme.Sun2;
                int d = down ? -28 : (hot ? 22 : 0);
                using (LinearGradientBrush b = new LinearGradientBrush(new RectangleF(0, 0, Width, Height + 1), SmdTheme.Mix(c1, d), SmdTheme.Mix(c2, d), 90f)) { g.FillPath(b, path); }
                txt = SmdTheme.SunText;
            } else {
                using (SolidBrush b = new SolidBrush(Color.FromArgb(down ? 70 : (hot ? 52 : 26), SmdTheme.Moon))) { g.FillPath(b, path); }
                using (Pen p = new Pen(hot ? SmdTheme.Moon : SmdTheme.Lilac, 1.5f)) { g.DrawPath(p, path); }
                txt = SmdTheme.Moon;
            }
            if (Focused && Enabled && ShowFocusCues) {
                RectangleF fr = new RectangleF(r.X + 2.5f * sc, r.Y + 2.5f * sc, r.Width - 5f * sc, r.Height - 5f * sc);
                using (GraphicsPath fp = SmdTheme.Round(fr, Math.Max(2f, rad - 2f * sc)))
                using (Pen p = new Pen(Color.FromArgb(primary ? 160 : 200, primary ? SmdTheme.SunText : SmdTheme.Moon), 1f)) { g.DrawPath(p, fp); }
            }
        }
        Rectangle tr = new Rectangle((int)(6 * sc), 0, Width - (int)(12 * sc), Height);
        TextRenderer.DrawText(g, Text, Font, tr, txt, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
    }
}

public class SmdCard : Panel {
    public SmdCard() {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
    }
    public override string Text { get { return base.Text; } set { base.Text = value; Invalidate(); } }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        base.OnPaintBackground(e);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float sc = g.DpiX / 96f;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
        using (GraphicsPath path = SmdTheme.Round(r, 12f * sc)) {
            using (SolidBrush b = new SolidBrush(Color.FromArgb(232, SmdTheme.Surface))) { g.FillPath(b, path); }
            using (Pen p = new Pen(SmdTheme.Border, 1f)) { g.DrawPath(p, path); }
        }
        if (!string.IsNullOrEmpty(Text)) {
            using (Font f = new Font("Segoe UI Semibold", 9.5f))
                TextRenderer.DrawText(g, Text, f, new Point((int)(14 * sc), (int)(8 * sc)), SmdTheme.Moon, TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding);
        }
    }
}

public class SmdHeader : Control {
    public string Subtitle = "";
    public string RightText = "";
    public float WordSize = 20f;
    public SmdHeader() {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
        TabStop = false;
    }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        base.OnPaintBackground(e);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        float sc = g.DpiX / 96f;
        using (SolidBrush b = new SolidBrush(Color.FromArgb(64, 6, 8, 30))) { g.FillRectangle(b, 0, 0, Width, Height); }
        using (Pen p = new Pen(Color.FromArgb(150, SmdTheme.Border))) { g.DrawLine(p, 0, Height - 1, Width, Height - 1); }
        float pad = 16f * sc;
        float isz = Height * 0.66f;
        float x = pad;
        Bitmap logo = SmdTheme.Logo();
        if (logo != null) { g.DrawImage(logo, new RectangleF(x, (Height - isz) / 2f, isz, isz)); x += isz + 12f * sc; }
        using (StringFormat sf = new StringFormat(StringFormat.GenericTypographic))
        using (Font fw = new Font("Segoe UI Semibold", WordSize, FontStyle.Regular, GraphicsUnit.Point))
        using (Font fs = new Font("Segoe UI", 9f, FontStyle.Regular, GraphicsUnit.Point)) {
            sf.FormatFlags |= StringFormatFlags.MeasureTrailingSpaces | StringFormatFlags.NoWrap;
            float wh = fw.GetHeight(g), sh = fs.GetHeight(g);
            bool hasSub = !string.IsNullOrEmpty(Subtitle);
            float block = wh + (hasSub ? sh + 1f * sc : 0f);
            float y0 = (Height - block) / 2f;
            float w1 = g.MeasureString("Sun", fw, 10000, sf).Width;
            float w2 = g.MeasureString("Moon", fw, 10000, sf).Width;
            using (SolidBrush b1 = new SolidBrush(SmdTheme.Sun1))
            using (SolidBrush b2 = new SolidBrush(SmdTheme.Moon))
            using (SolidBrush b3 = new SolidBrush(Color.White)) {
                g.DrawString("Sun", fw, b1, x, y0, sf);
                g.DrawString("Moon", fw, b2, x + w1, y0, sf);
                g.DrawString("Desk", fw, b3, x + w1 + w2, y0, sf);
            }
            if (hasSub) using (SolidBrush bs = new SolidBrush(SmdTheme.Text2)) { g.DrawString(Subtitle, fs, bs, x + 1f, y0 + wh + 1f * sc, sf); }
            if (!string.IsNullOrEmpty(RightText)) {
                float rw = g.MeasureString(RightText, fs, 10000, sf).Width;
                using (SolidBrush br = new SolidBrush(SmdTheme.Lilac)) { g.DrawString(RightText, fs, br, Width - pad - rw, y0 + wh - sh - 3f * sc, sf); }
            }
        }
    }
}

public class SmdTextBox : TextBox {
    public SmdTextBox() { BorderStyle = BorderStyle.FixedSingle; BackColor = SmdTheme.Field; ForeColor = SmdTheme.Text; }
    protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); if (Multiline) SmdTheme.DarkScroll(Handle); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); SmdTheme.PaintBorder(this, IntPtr.Zero, true); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); SmdTheme.PaintBorder(this, IntPtr.Zero, false); }
    protected override void WndProc(ref Message m) {
        base.WndProc(ref m);
        if (m.Msg == 0x85) SmdTheme.PaintBorder(this, IntPtr.Zero, Focused);
        else if (m.Msg == 0x317) SmdTheme.PaintBorder(this, m.WParam, Focused);
    }
}

public class SmdListBox : ListBox {
    public SmdListBox() {
        BorderStyle = BorderStyle.FixedSingle; BackColor = SmdTheme.Field; ForeColor = SmdTheme.Text;
        DrawMode = DrawMode.OwnerDrawFixed; ItemHeight = 28;
    }
    protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); SmdTheme.DarkScroll(Handle); }
    protected override void OnDrawItem(DrawItemEventArgs e) {
        if (e.Index < 0) return;
        bool sel = (e.State & DrawItemState.Selected) != 0;
        using (SolidBrush b = new SolidBrush(sel ? SmdTheme.Border : SmdTheme.Field)) { e.Graphics.FillRectangle(b, e.Bounds); }
        if (sel) using (SolidBrush s = new SolidBrush(SmdTheme.Sun1)) { e.Graphics.FillRectangle(s, e.Bounds.X, e.Bounds.Y, 3, e.Bounds.Height); }
        TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), Font, new Rectangle(e.Bounds.X + 10, e.Bounds.Y, e.Bounds.Width - 12, e.Bounds.Height), SmdTheme.Text, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
    protected override void WndProc(ref Message m) {
        base.WndProc(ref m);
        if (m.Msg == 0x85) SmdTheme.PaintBorder(this, IntPtr.Zero, Focused);
        else if (m.Msg == 0x317) SmdTheme.PaintBorder(this, m.WParam, Focused);
    }
}

public class SmdCombo : ComboBox {
    public SmdCombo() {
        DrawMode = DrawMode.OwnerDrawFixed; FlatStyle = FlatStyle.Flat;
        BackColor = SmdTheme.Field; ForeColor = SmdTheme.Text; ItemHeight = 21;
    }
    protected override void OnDrawItem(DrawItemEventArgs e) {
        bool face = (e.State & DrawItemState.ComboBoxEdit) != 0;
        bool sel = (e.State & DrawItemState.Selected) != 0 && !face;
        using (SolidBrush b = new SolidBrush(sel ? SmdTheme.Border : SmdTheme.Field)) { e.Graphics.FillRectangle(b, e.Bounds); }
        if (e.Index < 0) return;
        TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), Font, new Rectangle(e.Bounds.X + 4, e.Bounds.Y, e.Bounds.Width - 4, e.Bounds.Height),
            Enabled ? SmdTheme.Text : SmdTheme.Text2, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
    protected override void WndProc(ref Message m) {
        base.WndProc(ref m);
        if (m.Msg == 0xF) Chrome(IntPtr.Zero);
        else if (m.Msg == 0x317) Chrome(m.WParam);
    }
    void Chrome(IntPtr hdc) {
        try {
            if (!IsHandleCreated) return;
            Graphics g = (hdc == IntPtr.Zero) ? Graphics.FromHwnd(Handle) : Graphics.FromHdc(hdc);
            using (g) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                float sc = g.DpiX / 96f;
                int bw = (int)(24 * sc);
                Rectangle btn = new Rectangle(Width - bw - 1, 1, bw, Height - 2);
                using (SolidBrush b = new SolidBrush(SmdTheme.Field)) { g.FillRectangle(b, btn); }
                float cx = btn.X + btn.Width / 2f, cy = btn.Y + btn.Height / 2f, w = 4.5f * sc;
                using (Pen p = new Pen(Enabled ? SmdTheme.Moon : SmdTheme.Lilac, 1.7f * sc)) {
                    p.StartCap = LineCap.Round; p.EndCap = LineCap.Round; p.LineJoin = LineJoin.Round;
                    g.DrawLines(p, new PointF[] { new PointF(cx - w, cy - w / 2f), new PointF(cx, cy + w / 2f), new PointF(cx + w, cy - w / 2f) });
                }
                using (Pen p = new Pen((Focused || DroppedDown) ? SmdTheme.Moon : SmdTheme.Border)) { g.DrawRectangle(p, 0, 0, Width - 1, Height - 1); }
            }
        } catch (Exception) { }
    }
}

public class SmdCheck : CheckBox {
    bool hot;
    public SmdCheck() {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent; Cursor = Cursors.Hand;
    }
    protected override void OnMouseEnter(EventArgs e) { hot = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hot = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnCheckedChanged(EventArgs e) { base.OnCheckedChanged(e); Invalidate(); }
    protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); Invalidate(); }
    protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        base.OnPaintBackground(e);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float sc = g.DpiX / 96f;
        float bs = 20f * sc;
        int tx = (int)(bs + 10f * sc);
        Rectangle tr = new Rectangle(tx, 0, Math.Max(10, Width - tx), Height);
        Size sz = TextRenderer.MeasureText(g, Text, Font, new Size(tr.Width, 1000), TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
        float lineH = Font.GetHeight(g);
        float top = (Height - sz.Height) / 2f;
        float by = top + (lineH - bs) / 2f;
        RectangleF box = new RectangleF(1f, by, bs, bs);
        using (GraphicsPath path = SmdTheme.Round(box, 5f * sc)) {
            if (Checked) {
                Color c1 = Enabled ? SmdTheme.Sun1 : Color.FromArgb(120, SmdTheme.Lilac);
                Color c2 = Enabled ? SmdTheme.Sun2 : Color.FromArgb(120, SmdTheme.Lilac);
                using (LinearGradientBrush b = new LinearGradientBrush(box, c1, c2, 90f)) { g.FillPath(b, path); }
            } else {
                using (SolidBrush b = new SolidBrush(SmdTheme.Field)) { g.FillPath(b, path); }
                using (Pen p = new Pen(hot && Enabled ? SmdTheme.Moon : SmdTheme.Lilac, 1.5f)) { g.DrawPath(p, path); }
            }
        }
        if (Checked) {
            using (Pen p = new Pen(Enabled ? SmdTheme.SunText : Color.FromArgb(200, SmdTheme.Field), 2.2f * sc)) {
                p.StartCap = LineCap.Round; p.EndCap = LineCap.Round; p.LineJoin = LineJoin.Round;
                g.DrawLines(p, new PointF[] { new PointF(box.X + bs * 0.24f, box.Y + bs * 0.54f), new PointF(box.X + bs * 0.43f, box.Y + bs * 0.72f), new PointF(box.X + bs * 0.77f, box.Y + bs * 0.30f) });
            }
        }
        if (Focused && ShowFocusCues) using (Pen p = new Pen(Color.FromArgb(140, SmdTheme.Moon), 1f)) { p.DashStyle = DashStyle.Dot; g.DrawRectangle(p, 0, 0, Width - 1, Height - 1); }
        TextRenderer.DrawText(g, Text, Font, new Rectangle(tx, (int)top, tr.Width, sz.Height + 2), Enabled ? SmdTheme.Text : Color.FromArgb(150, SmdTheme.Text2),
            TextFormatFlags.Left | TextFormatFlags.Top | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
    }
}

public class SmdProgress : Control {
    int val, min = 0, max = 100;
    bool marquee; float pos;
    Timer tm;
    public SmdProgress() {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent; TabStop = false;
    }
    public int Value { get { return val; } set { val = Math.Max(min, Math.Min(max, value)); Invalidate(); } }
    public int Minimum { get { return min; } set { min = value; Invalidate(); } }
    public int Maximum { get { return max; } set { max = Math.Max(value, min + 1); Invalidate(); } }
    public bool Marquee {
        get { return marquee; }
        set {
            marquee = value;
            if (value) {
                if (tm == null) { tm = new Timer(); tm.Interval = 30; tm.Tick += delegate { pos += 0.015f; if (pos > 1.3f) pos = -0.3f; Invalidate(); }; }
                tm.Start();
            } else if (tm != null) tm.Stop();
            Invalidate();
        }
    }
    protected override void Dispose(bool disposing) { if (disposing && tm != null) { tm.Stop(); tm.Dispose(); } base.Dispose(disposing); }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g = e.Graphics;
        base.OnPaintBackground(e);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float sc = g.DpiX / 96f;
        float h = Math.Min(Height - 2f, 10f * sc);
        RectangleF tr = new RectangleF(0.5f, (Height - h) / 2f, Width - 1f, h);
        using (GraphicsPath tp = SmdTheme.Round(tr, h / 2f)) {
            using (SolidBrush b = new SolidBrush(SmdTheme.Field)) { g.FillPath(b, tp); }
            using (Pen p = new Pen(SmdTheme.Border, 1f)) { g.DrawPath(p, tp); }
            float fx, fw;
            if (marquee) { fw = tr.Width * 0.3f; fx = tr.X + tr.Width * pos; }
            else { fw = tr.Width * (val - min) / (float)(max - min); fx = tr.X; }
            float x0 = Math.Max(tr.X, fx), x1 = Math.Min(tr.Right, fx + fw);
            if (x1 - x0 > 2f) {
                RectangleF fr = new RectangleF(x0, tr.Y, x1 - x0, tr.Height);
                using (GraphicsPath fp = SmdTheme.Round(fr, h / 2f))
                using (LinearGradientBrush b = new LinearGradientBrush(new RectangleF(tr.X, tr.Y, Math.Max(1f, tr.Width), tr.Height + 1f), SmdTheme.Sun1, SmdTheme.Sun2, 0f)) { g.FillPath(b, fp); }
            }
        }
    }
}
'@

function Initialize-Tema {
    if (-not ('SmdForm' -as [type])) {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        Add-Type -TypeDefinition $Script:TemaCodigo -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing'
    }
    if (Test-Path -LiteralPath $Script:TemaIconePath) { [SmdTheme]::IconPath = $Script:TemaIconePath }
}

# Compila uma vez por processo (todas as janelas usam as mesmas classes).
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Initialize-Tema

# Deixa o processo ciente do DPI (as janelas escalam por AutoScaleMode=Dpi). Chamar antes da primeira janela.
function Enable-DpiTema { try { [SmdTheme]::DpiAware() } catch { } }

# Fator de escala do DPI da janela (1.0 = 96 dpi). Para posicoes calculadas em tempo de execucao.
function Get-EscalaTema {
    param($Form)
    try { return [Math]::Max(1.0, [double]$Form.DeviceDpi / 96.0) } catch { return 1.0 }
}

function New-FormTema {
    param([string]$Titulo, [int]$Largura, [int]$Altura, [string]$Borda = 'FixedDialog', [string]$Posicao = 'CenterScreen')
    Enable-DpiTema
    $f = New-Object SmdForm
    $f.Text = $Titulo
    $f.StartPosition = $Posicao
    $f.FormBorderStyle = $Borda
    $f.MaximizeBox = $false
    if ($Borda -eq 'FixedDialog') { $f.MinimizeBox = $false }
    $f.ClientSize = New-Object Drawing.Size($Largura, $Altura)
    return $f
}

function New-CabecalhoTema {
    param([string]$Subtitulo = '', [string]$Direita = '', [int]$Largura = 520, [int]$Altura = 76, [float]$TamanhoNome = 20)
    $h = New-Object SmdHeader
    $h.SetBounds(0, 0, $Largura, $Altura)
    $h.Subtitle = $Subtitulo; $h.RightText = $Direita; $h.WordSize = $TamanhoNome
    return $h
}

# Cabecalho compacto de dialogo: empurra os controles ja existentes para baixo e aumenta a janela.
function Add-CabecalhoTema {
    param($Form, [string]$Subtitulo = '', [int]$Altura = 52)
    foreach ($c in @($Form.Controls)) { $c.Top = $c.Top + $Altura }
    $Form.ClientSize = New-Object Drawing.Size($Form.ClientSize.Width, ($Form.ClientSize.Height + $Altura))
    $h = New-CabecalhoTema -Subtitulo $Subtitulo -Largura $Form.ClientSize.Width -Altura $Altura -TamanhoNome 15
    $Form.Controls.Add($h)
    return $h
}

function New-BotaoTema {
    param([string]$Texto, [string]$Tipo = 'secondary', [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 32, [double]$Fonte = 0)
    $b = New-Object SmdButton
    $b.Kind = $Tipo; $b.Text = $Texto; $b.SetBounds($X, $Y, $W, $H)
    if ($Fonte -gt 0) { $b.Font = New-Object Drawing.Font('Segoe UI Semibold', [single]$Fonte) }
    return $b
}
function New-BotaoPrimario   { param([string]$Texto, [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 32, [double]$Fonte = 0) New-BotaoTema $Texto 'primary' $X $Y $W $H $Fonte }
function New-BotaoSecundario { param([string]$Texto, [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 32, [double]$Fonte = 0) New-BotaoTema $Texto 'secondary' $X $Y $W $H $Fonte }
function New-BotaoPerigo     { param([string]$Texto, [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 32, [double]$Fonte = 0) New-BotaoTema $Texto 'danger' $X $Y $W $H $Fonte }

function New-CampoTexto {
    param([int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 26, [switch]$Senha)
    $t = New-Object SmdTextBox
    $t.SetBounds($X, $Y, $W, $H)
    if ($Senha) { $t.UseSystemPasswordChar = $true }
    return $t
}

function New-ComboTema {
    param([int]$X = 0, [int]$Y = 0, [int]$W = 100, [string]$Estilo = 'DropDownList')
    $c = New-Object SmdCombo
    $c.DropDownStyle = $Estilo
    $c.SetBounds($X, $Y, $W, 29)
    return $c
}

function New-CartaoTema {
    param([string]$Titulo = '', [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 100)
    $c = New-Object SmdCard
    $c.Text = $Titulo; $c.SetBounds($X, $Y, $W, $H)
    return $c
}

function New-CaixaTema {
    param([string]$Texto, [int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 28)
    $c = New-Object SmdCheck
    $c.Text = $Texto; $c.SetBounds($X, $Y, $W, $H)
    return $c
}

function New-BarraTema {
    param([int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 18)
    $b = New-Object SmdProgress
    $b.SetBounds($X, $Y, $W, $H)
    return $b
}

function New-ListaTema {
    param([int]$X = 0, [int]$Y = 0, [int]$W = 100, [int]$H = 100)
    $l = New-Object SmdListBox
    $l.SetBounds($X, $Y, $W, $H)
    return $l
}

# Passa pelos controles ja criados: rotulos e paineis transparentes sobre o degrade, links na cor da lua,
# cinza vira o texto secundario. (Botoes, campos e cartoes ja nascem temados.)
function Set-TemaControles {
    param($Pai)
    foreach ($c in $Pai.Controls) {
        if ($c -is [System.Windows.Forms.LinkLabel]) {
            $c.BackColor = [Drawing.Color]::Transparent
            $c.LinkColor = [SmdTheme]::Moon; $c.ActiveLinkColor = [SmdTheme]::Sun1; $c.VisitedLinkColor = [SmdTheme]::Moon
            $c.DisabledLinkColor = [SmdTheme]::Lilac; $c.LinkBehavior = 'HoverUnderline'
        } elseif ($c -is [System.Windows.Forms.Label]) {
            $c.BackColor = [Drawing.Color]::Transparent
            $a = $c.ForeColor.ToArgb()
            if ($a -eq [Drawing.Color]::Gray.ToArgb() -or $a -eq [Drawing.Color]::Black.ToArgb() -or $a -eq [Drawing.SystemColors]::ControlText.ToArgb()) {
                $c.ForeColor = $(if ($a -eq [Drawing.Color]::Gray.ToArgb()) { [SmdTheme]::Text2 } else { [SmdTheme]::Text })
            }
        } elseif ($c.GetType() -eq [System.Windows.Forms.Panel]) {
            $c.BackColor = [Drawing.Color]::Transparent
        }
        if ($c.Controls.Count -gt 0) { Set-TemaControles $c }
    }
}
