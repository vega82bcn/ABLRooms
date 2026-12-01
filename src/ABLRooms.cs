// ABLRooms - render engine (.NET) for an ABL Backrooms-style raycaster.
// Game logic lives in ABLRooms.p; this assembly only draws frames and reads keys.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

namespace ABLRooms
{
    /// <summary>Window that shows the rendered frame and tracks keyboard state.</summary>
    public class GameForm : Form
    {
        public const int RW = 320, RH = 200, SCALE = 3;

        private readonly bool[] down = new bool[256];
        private readonly bool[] hit = new bool[256];
        private readonly Bitmap frame;
        private readonly Engine engine;
        private readonly Font hudFont = new Font("Consolas", 13f, FontStyle.Bold);
        private readonly Font bannerFont = new Font("Consolas", 44f, FontStyle.Bold);
        private string hud = "";
        private string banner = "";
        private int bannerAlpha;

        public bool ShowMap { get; set; }

        public GameForm()
        {
            Text = "ABLRooms";
            ClientSize = new Size(RW * SCALE, RH * SCALE);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            BackColor = Color.Black;
            KeyPreview = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                     ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);
            frame = new Bitmap(RW, RH, PixelFormat.Format32bppRgb);
            engine = new Engine(RW, RH);

            // window icon embedded at build time (ico\isi.ico)
            using (var s = GetType().Assembly.GetManifestResourceStream("ABLRooms.isi.ico"))
                if (s != null) Icon = new Icon(s);
        }

        public void SetMap(int width, int height, string cells) { engine.SetMap(width, height, cells); }
        public void SetHud(string text) { hud = text ?? ""; }
        public void SetBanner(string text, int alpha)
        {
            banner = text ?? "";
            bannerAlpha = Math.Max(0, Math.Min(255, alpha));
        }

        public void ClearSprites() { engine.ClearSprites(); }
        public void AddSprite(double x, double y, int kind, int frame) { engine.AddSprite(x, y, kind, frame); }

        public bool IsDown(int key) { return key >= 0 && key < 256 && down[key]; }

        /// <summary>True once per physical key press (edge-triggered).</summary>
        public bool WasPressed(int key)
        {
            if (key < 0 || key >= 256) return false;
            bool r = hit[key];
            hit[key] = false;
            return r;
        }

        public void RenderFrame(double px, double py, double angle, double bob)
        {
            engine.Render(px, py, angle, bob, ShowMap);
            BitmapData bd = frame.LockBits(new Rectangle(0, 0, RW, RH), ImageLockMode.WriteOnly, PixelFormat.Format32bppRgb);
            Marshal.Copy(engine.Pixels, 0, bd.Scan0, RW * RH);
            frame.UnlockBits(bd);
            Invalidate();
        }

        private void Press(Keys k)
        {
            int c = (int)(k & Keys.KeyCode);
            if (c >= 256) return;
            if (!down[c]) hit[c] = true;
            down[c] = true;
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            const int WM_KEYDOWN = 0x100;
            Keys kc = keyData & Keys.KeyCode;
            if (msg.Msg == WM_KEYDOWN &&
                (kc == Keys.Left || kc == Keys.Right || kc == Keys.Up || kc == Keys.Down))
            {
                Press(kc);
                return true; // keep arrows away from focus navigation
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        protected override void OnKeyDown(KeyEventArgs e) { Press(e.KeyCode); e.Handled = true; base.OnKeyDown(e); }

        protected override void OnKeyUp(KeyEventArgs e)
        {
            int c = (int)e.KeyCode;
            if (c < 256) down[c] = false;
            base.OnKeyUp(e);
        }

        protected override void OnDeactivate(EventArgs e) { Array.Clear(down, 0, down.Length); base.OnDeactivate(e); }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(frame, ClientRectangle);
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;

            if (hud.Length > 0)
            {
                using (var shadow = new SolidBrush(Color.FromArgb(180, 0, 0, 0)))
                    g.DrawString(hud, hudFont, shadow, 13, 13);
                using (var fg = new SolidBrush(Color.FromArgb(170, 255, 120)))
                    g.DrawString(hud, hudFont, fg, 11, 11);
            }

            if (banner.Length > 0 && bannerAlpha > 0)
            {
                using (var sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
                using (var shadow = new SolidBrush(Color.FromArgb(bannerAlpha, 0, 0, 0)))
                using (var fg = new SolidBrush(Color.FromArgb(bannerAlpha, 120, 255, 90)))
                {
                    RectangleF r = ClientRectangle;
                    RectangleF rs = r; rs.Offset(4, 4);
                    g.DrawString(banner, bannerFont, shadow, rs, sf);
                    g.DrawString(banner, bannerFont, fg, r, sf);
                }
            }
        }
    }

    /// <summary>Software raycaster with textured walls, floor and ceiling.</summary>
    public class Engine
    {
        private const int TS = 64;
        private const int FogR = 6, FogG = 12, FogB = 4;

        public readonly int W, H;
        public readonly int[] Pixels;

        private readonly Random rnd = new Random();
        private readonly int[] texWall, texPillar, texExit, texFloor, texCeil, texLight;
        private int mw, mh;
        private char[] map = new char[0];
        private double flicker = 1.0, flickTarget = 1.0;

        // sprites: transparent key and an emissive (fog-immune) colour
        private const int CLEAR = 0x00FF00FF;
        private const int GLOW = 0x009CFF6E;
        private struct Sprite { public double X, Y; public int Kind, Frame; }
        private readonly List<Sprite> sprites = new List<Sprite>();
        private readonly int[][] texEntity;
        private readonly double[] zbuf;

        public void ClearSprites() { sprites.Clear(); }
        public void AddSprite(double x, double y, int kind, int frame)
        {
            Sprite s; s.X = x; s.Y = y; s.Kind = kind; s.Frame = frame;
            sprites.Add(s);
        }

        public Engine(int w, int h)
        {
            W = w; H = h;
            Pixels = new int[w * h];
            texWall = MakeWall(false);
            texPillar = MakeWall(true);
            texExit = MakeExit();
            texFloor = MakeCarpet();
            texCeil = MakeCeiling(false);
            texLight = MakeCeiling(true);
            texEntity = new int[][] { MakeEntity(0), MakeEntity(1) };
            zbuf = new double[w];
        }

        public void SetMap(int w, int h, string s)
        {
            mw = w; mh = h;
            map = new char[w * h];
            for (int i = 0; i < map.Length; i++) map[i] = (s != null && i < s.Length) ? s[i] : '#';
        }

        private char At(int x, int y)
        {
            if (x < 0 || y < 0 || x >= mw || y >= mh) return '#';
            return map[y * mw + x];
        }

        private static bool Solid(char c) { return c == '#' || c == 'P' || c == 'E'; }

        private double Fog(double d)
        {
            double f = flicker / (1.0 + d * d * 0.045);
            return f > 1 ? 1 : f;
        }

        private static int Shade(int c, double f)
        {
            int r = (c >> 16) & 255, g = (c >> 8) & 255, b = c & 255;
            r = FogR + (int)((r - FogR) * f);
            g = FogG + (int)((g - FogG) * f);
            b = FogB + (int)((b - FogB) * f);
            return (r << 16) | (g << 8) | b;
        }

        public void Render(double px, double py, double ang, double bob, bool showMap)
        {
            // fluorescent flicker
            if (rnd.NextDouble() < 0.012) flickTarget = 0.45 + rnd.NextDouble() * 0.3;
            else if (rnd.NextDouble() < 0.2) flickTarget = 1.0;
            flicker += (flickTarget - flicker) * 0.5;

            double dirX = Math.Cos(ang), dirY = Math.Sin(ang);
            double planeX = -dirY * 0.66, planeY = dirX * 0.66;
            // bob arrives in 200-line units; scale to the real resolution
            int horizon = H / 2 + (int)Math.Round(bob * H / 200.0);
            double camH = 0.5 * H;

            // floor + ceiling
            double rdx0 = dirX - planeX, rdy0 = dirY - planeY;
            double rdx1 = dirX + planeX, rdy1 = dirY + planeY;
            int fogColor = (FogR << 16) | (FogG << 8) | FogB;
            for (int y = 0; y < H; y++)
            {
                int row = y * W;
                int p = y - horizon;
                if (p == 0) { for (int x = 0; x < W; x++) Pixels[row + x] = fogColor; continue; }
                bool floor = p > 0;
                double rowDist = camH / Math.Abs(p);
                double stepX = rowDist * (rdx1 - rdx0) / W, stepY = rowDist * (rdy1 - rdy0) / W;
                double fx = px + rowDist * rdx0, fy = py + rowDist * rdy0;
                double fog = Fog(rowDist);
                for (int x = 0; x < W; x++)
                {
                    int cx = (int)Math.Floor(fx), cy = (int)Math.Floor(fy);
                    int tx = (int)((fx - cx) * TS) & (TS - 1), ty = (int)((fy - cy) * TS) & (TS - 1);
                    int c; double f = fog;
                    if (floor) c = texFloor[ty * TS + tx];
                    else if (((cx & 3) == 1) && ((cy & 3) == 1))
                    {
                        c = texLight[ty * TS + tx];
                        f = Math.Max(f, 0.85 * flicker);
                    }
                    else c = texCeil[ty * TS + tx];
                    Pixels[row + x] = Shade(c, f);
                    fx += stepX; fy += stepY;
                }
            }

            // walls (DDA)
            for (int x = 0; x < W; x++)
            {
                double camX = 2.0 * x / W - 1;
                double rdx = dirX + planeX * camX, rdy = dirY + planeY * camX;
                int mx = (int)Math.Floor(px), my = (int)Math.Floor(py);
                double ddx = rdx == 0 ? 1e30 : Math.Abs(1 / rdx);
                double ddy = rdy == 0 ? 1e30 : Math.Abs(1 / rdy);
                int sx, sy; double sdx, sdy;
                if (rdx < 0) { sx = -1; sdx = (px - mx) * ddx; } else { sx = 1; sdx = (mx + 1.0 - px) * ddx; }
                if (rdy < 0) { sy = -1; sdy = (py - my) * ddy; } else { sy = 1; sdy = (my + 1.0 - py) * ddy; }

                int side = 0; char hitc = '#';
                for (int guard = 0; guard < 512; guard++)
                {
                    if (sdx < sdy) { sdx += ddx; mx += sx; side = 0; }
                    else { sdy += ddy; my += sy; side = 1; }
                    char c = At(mx, my);
                    if (Solid(c)) { hitc = c; break; }
                }

                double perp = side == 0 ? sdx - ddx : sdy - ddy;
                if (perp < 1e-4) perp = 1e-4;
                zbuf[x] = perp;
                int lh = (int)(H / perp);
                if (lh < 1) continue;
                int ds = horizon - lh / 2, de = horizon + lh / 2;

                double wallX = side == 0 ? py + perp * rdy : px + perp * rdx;
                wallX -= Math.Floor(wallX);
                int tx = (int)(wallX * TS);
                // keep textures left-to-right for this plane orientation (y grows downward)
                if (side == 0 && rdx < 0) tx = TS - tx - 1;
                if (side == 1 && rdy > 0) tx = TS - tx - 1;
                tx &= TS - 1;

                int[] tex = hitc == 'P' ? texPillar : hitc == 'E' ? texExit : texWall;
                double f = Fog(perp);
                if (side == 1) f *= 0.82;
                if (hitc == 'E') f = Math.Max(f, 0.75);

                int y0 = Math.Max(ds, 0), y1 = Math.Min(de, H - 1);
                double step = (double)TS / lh;
                double tp = (y0 - ds) * step;
                for (int y = y0; y <= y1; y++)
                {
                    int ty = (int)tp & (TS - 1);
                    tp += step;
                    Pixels[y * W + x] = Shade(tex[ty * TS + tx], f);
                }
            }

            DrawSprites(px, py, dirX, dirY, planeX, planeY, horizon);
            if (showMap) DrawMap(px, py, dirX, dirY);
        }

        private void DrawSprites(double px, double py, double dirX, double dirY,
                                 double planeX, double planeY, int horizon)
        {
            // far to near so closer figures overdraw farther ones
            sprites.Sort(delegate(Sprite a, Sprite b)
            {
                double da = (a.X - px) * (a.X - px) + (a.Y - py) * (a.Y - py);
                double db = (b.X - px) * (b.X - px) + (b.Y - py) * (b.Y - py);
                return db.CompareTo(da);
            });

            double invDet = 1.0 / (planeX * dirY - dirX * planeY);
            foreach (Sprite s in sprites)
            {
                double rx = s.X - px, ry = s.Y - py;
                double tX = invDet * (dirY * rx - dirX * ry);
                double tY = invDet * (-planeY * rx + planeX * ry);
                if (tY <= 0.1) continue;

                int screenX = (int)(W / 2 * (1 + tX / tY));
                int size = (int)(H / tY);
                if (size < 1) continue;
                int left = screenX - size / 2, top = horizon - size / 2;
                int[] tex = texEntity[(s.Frame & 1)];
                double f = Fog(tY);

                int x0 = Math.Max(left, 0), x1 = Math.Min(left + size, W);
                int y0 = Math.Max(top, 0), y1 = Math.Min(top + size, H);
                for (int x = x0; x < x1; x++)
                {
                    if (tY >= zbuf[x]) continue;
                    int tx = (x - left) * TS / size;
                    for (int y = y0; y < y1; y++)
                    {
                        int c = tex[((y - top) * TS / size) * TS + tx];
                        if (c == CLEAR) continue;
                        Pixels[y * W + x] = c == GLOW ? GLOW : Shade(c, f);
                    }
                }
            }
        }

        /// <summary>Tall dark humanoid with glowing eyes; frame 0/1 = walk cycle.</summary>
        private int[] MakeEntity(int frame)
        {
            int[] t = new int[TS * TS];
            for (int i = 0; i < t.Length; i++) t[i] = CLEAR;
            Action<int, int, int, int> rect = delegate(int x0, int y0, int x1, int y1)
            {
                for (int y = y0; y <= y1; y++)
                    for (int x = x0; x <= x1; x++)
                    {
                        int n = rnd.Next(0, 6);
                        t[y * TS + x] = Rgb(10 + n, 16 + n, 9 + n);
                    }
            };
            // head
            for (int y = 2; y <= 15; y++)
                for (int x = 25; x <= 38; x++)
                    if ((x - 31.5) * (x - 31.5) + (y - 8.5) * (y - 8.5) <= 42) { int n = rnd.Next(0, 6); t[y * TS + x] = Rgb(10 + n, 16 + n, 9 + n); }
            rect(29, 15, 34, 17);          // neck
            rect(24, 18, 39, 42);          // torso
            int sw = frame == 0 ? 0 : 2;   // arm swing
            rect(20, 19 + sw, 23, 44 + sw);
            rect(40, 19 - sw, 43, 44 - sw);
            if (frame == 0) { rect(25, 43, 30, 63); rect(33, 43, 38, 63); }
            else { rect(23, 43, 28, 62); rect(35, 43, 40, 63); }
            // eyes
            t[9 * TS + 28] = GLOW; t[9 * TS + 29] = GLOW; t[10 * TS + 28] = GLOW; t[10 * TS + 29] = GLOW;
            t[9 * TS + 34] = GLOW; t[9 * TS + 35] = GLOW; t[10 * TS + 34] = GLOW; t[10 * TS + 35] = GLOW;
            return t;
        }

        private void DrawMap(double px, double py, double dirX, double dirY)
        {
            int cs = Math.Max(2, H / 100);
            int ox = W - mw * cs - 8, oy = 8;
            for (int y = 0; y < mh; y++)
                for (int x = 0; x < mw; x++)
                {
                    char c = map[y * mw + x];
                    int col = c == 'E' ? 0x78FF5A : Solid(c) ? 0x3C7A28 : 0x0A1608;
                    for (int dy = 0; dy < cs; dy++)
                        for (int dx = 0; dx < cs; dx++)
                        {
                            int sx = ox + x * cs + dx, sy = oy + y * cs + dy;
                            if (sx >= 0 && sx < W && sy < H) Pixels[sy * W + sx] = col;
                        }
                }
            foreach (Sprite s in sprites)
            {
                int sx = ox + (int)(s.X * cs), sy = oy + (int)(s.Y * cs);
                for (int d = 0; d < 4; d++)
                {
                    int xx = sx + (d & 1), yy = sy + (d >> 1);
                    if (xx >= 0 && xx < W && yy >= 0 && yy < H) Pixels[yy * W + xx] = 0xE6FFC8;
                }
            }
            for (int i = 0; i < 6; i++)
            {
                int sx = ox + (int)((px + dirX * i * 0.5) * cs), sy = oy + (int)((py + dirY * i * 0.5) * cs);
                if (sx >= 0 && sx < W && sy >= 0 && sy < H) Pixels[sy * W + sx] = i == 0 ? 0xFFFFFF : 0xC8FFB4;
            }
        }

        // ---------- procedural textures ----------
        private static int Rgb(int r, int g, int b)
        {
            r = r < 0 ? 0 : r > 255 ? 255 : r;
            g = g < 0 ? 0 : g > 255 ? 255 : g;
            b = b < 0 ? 0 : b > 255 ? 255 : b;
            return (r << 16) | (g << 8) | b;
        }

        private int[] MakeWall(bool pillar)
        {
            int[] t = new int[TS * TS];
            for (int y = 0; y < TS; y++)
                for (int x = 0; x < TS; x++)
                {
                    int r = 104, g = 142, b = 62;
                    if (pillar) { r = 88; g = 122; b = 52; }
                    else
                    {
                        int sx = x % 16;
                        if (sx == 0 || sx == 1) { r -= 18; g -= 22; b -= 12; }
                        else if (sx == 8) { r += 10; g += 12; b += 6; }
                        int dy = y % 12, cx = (y / 12) % 2 == 0 ? 4 : 12;
                        if (Math.Abs(sx - cx) + Math.Abs(dy - 6) == 2) { r -= 14; g -= 16; b -= 9; }
                    }
                    int n = rnd.Next(-7, 8);
                    r += n; g += n; b += n / 2;
                    if (y >= TS - 6) { r = 52; g = 72; b = 34; if (y == TS - 6) { r = 82; g = 106; b = 50; } }
                    t[y * TS + x] = Rgb(r, g, b);
                }
            // damp stains
            for (int s = 0; s < 3; s++)
            {
                int cx = rnd.Next(TS), cy = rnd.Next(TS / 3, TS - 8), rad = rnd.Next(5, 12);
                for (int y = 0; y < TS; y++)
                    for (int x = 0; x < TS; x++)
                    {
                        double d = Math.Sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy) * 0.6);
                        if (d >= rad) continue;
                        double k = 1.0 - 0.22 * (1.0 - d / rad);
                        int c = t[y * TS + x];
                        t[y * TS + x] = Rgb((int)(((c >> 16) & 255) * k), (int)(((c >> 8) & 255) * k), (int)((c & 255) * k * 0.9));
                    }
            }
            return t;
        }

        private int[] MakeExit()
        {
            int[] t = MakeWall(false);
            for (int y = 16; y < TS; y++)
                for (int x = 14; x < 50; x++)
                {
                    bool frameEdge = x < 17 || x > 46 || y < 19;
                    t[y * TS + x] = frameEdge ? Rgb(60, 84, 40) : Rgb(14 + rnd.Next(4), 26 + rnd.Next(4), 12);
                }
            using (var bmp = new Bitmap(TS, TS))
            using (var g = Graphics.FromImage(bmp))
            using (var font = new Font("Arial", 7f, FontStyle.Bold, GraphicsUnit.Pixel))
            {
                g.Clear(Color.Black);
                g.FillRectangle(Brushes.Lime, 16, 3, 32, 11);
                g.TextRenderingHint = TextRenderingHint.SingleBitPerPixelGridFit;
                using (var sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
                    g.DrawString("EXIT", font, Brushes.Black, new RectangleF(16, 3, 32, 11), sf);
                for (int y = 3; y < 14; y++)
                    for (int x = 16; x < 48; x++)
                        t[y * TS + x] = bmp.GetPixel(x, y).G > 128 ? Rgb(120, 255, 90) : Rgb(10, 40, 8);
            }
            return t;
        }

        private int[] MakeCarpet()
        {
            int[] t = new int[TS * TS];
            int[] blot = new int[16 * 16];
            for (int i = 0; i < blot.Length; i++) blot[i] = rnd.Next(-8, 9);
            for (int y = 0; y < TS; y++)
                for (int x = 0; x < TS; x++)
                {
                    int n = rnd.Next(-12, 13) + blot[(y / 4) * 16 + x / 4];
                    t[y * TS + x] = Rgb(62 + n, 94 + n, 42 + n / 2);
                }
            return t;
        }

        private int[] MakeCeiling(bool light)
        {
            int[] t = new int[TS * TS];
            for (int y = 0; y < TS; y++)
                for (int x = 0; x < TS; x++)
                {
                    bool edge = x < 2 || y < 2;
                    int r = 168, g = 182, b = 132;
                    if (edge) { r = 112; g = 124; b = 86; }
                    else if (light && x > 6 && x < TS - 6 && y > 6 && y < TS - 6)
                    {
                        int band = (x % 12 < 2) ? -18 : 0;
                        r = 222 + band; g = 255 + band; b = 205 + band;
                    }
                    else if (x % 5 == 0 && y % 5 == 0) { r -= 30; g -= 30; b -= 24; }
                    int n = rnd.Next(-4, 5);
                    t[y * TS + x] = Rgb(r + n, g + n, b + n);
                }
            return t;
        }
    }
}
