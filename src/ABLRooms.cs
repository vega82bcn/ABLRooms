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
        public void SetPaletteColor(string symbol, int red, int green, int blue, int noise, bool glow)
        {
            if (!string.IsNullOrEmpty(symbol)) engine.SetPaletteColor(symbol[0], red, green, blue, noise, glow);
        }
        public void LoadSprite(int kind, int frame, int width, int height, string pixels) { engine.LoadSprite(kind, frame, width, height, pixels); }
        public void LoadTexture(int slot, string pixels) { engine.LoadTexture(slot, pixels); }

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
        // texture slots, filled from ABL with LoadTexture (black until then)
        public const int TexWall = 0, TexPillar = 1, TexExit = 2, TexFloor = 3, TexCeil = 4, TexLight = 5;
        private readonly int[][] textures = new int[6][];
        private int mw, mh;
        private char[] map = new char[0];
        private double flicker = 1.0, flickTarget = 1.0;

        // sprites: transparent texel and a flag bit for emissive (fog-immune) texels
        private const int CLEAR = -1;
        private const int EMIT = 0x01000000;
        private struct Sprite { public double X, Y; public int Kind, Frame; }
        private struct Ink { public int R, G, B, Noise; public bool Glow; }
        private readonly List<Sprite> sprites = new List<Sprite>();
        private readonly Dictionary<char, Ink> palette = new Dictionary<char, Ink>();
        private readonly Dictionary<int, List<int[]>> spriteTex = new Dictionary<int, List<int[]>>();
        private readonly double[] zbuf;

        public void ClearSprites() { sprites.Clear(); }
        public void AddSprite(double x, double y, int kind, int frame)
        {
            Sprite s; s.X = x; s.Y = y; s.Kind = kind; s.Frame = frame;
            sprites.Add(s);
        }

        public void SetPaletteColor(char symbol, int r, int g, int b, int noise, bool glow)
        {
            Ink ink; ink.R = r; ink.G = g; ink.B = b; ink.Noise = Math.Max(0, noise); ink.Glow = glow;
            palette[symbol] = ink;
        }

        /// <summary>Pixel art from ABL: width*height palette symbols, row by row,
        /// scaled to TS x TS. Symbols not in the palette become CLEAR.</summary>
        private int[] Paint(string what, int w, int h, string px)
        {
            if (w < 1 || h < 1 || px == null || px.Length != w * h)
                throw new ArgumentException(string.Format("{0}: expected {1} symbols, got {2}",
                    what, w * h, px == null ? 0 : px.Length));
            int[] t = new int[TS * TS];
            for (int y = 0; y < TS; y++)
                for (int x = 0; x < TS; x++)
                {
                    Ink ink;
                    if (!palette.TryGetValue(px[(y * h / TS) * w + x * w / TS], out ink)) { t[y * TS + x] = CLEAR; continue; }
                    int n = rnd.Next(-ink.Noise, ink.Noise + 1);
                    int c = Rgb(ink.R + n, ink.G + n, ink.B + n);
                    t[y * TS + x] = ink.Glow ? c | EMIT : c;
                }
            return t;
        }

        /// <summary>Texture painted in ABL: TS*TS comma-separated RGB integers
        /// (0xRRGGBB), row by row.</summary>
        public void LoadTexture(int slot, string csv)
        {
            if (slot < 0 || slot >= textures.Length)
                throw new ArgumentOutOfRangeException("slot", slot, "Texture slot must be 0.." + (textures.Length - 1));
            string[] cells = (csv ?? "").Split(',');
            if (cells.Length != TS * TS)
                throw new ArgumentException(string.Format("Texture {0}: expected {1} pixels, got {2}",
                    slot, TS * TS, cells.Length));
            int[] t = new int[TS * TS];
            for (int i = 0; i < t.Length; i++) t[i] = int.Parse(cells[i]) & 0xFFFFFF;
            textures[slot] = t;
        }

        public void LoadSprite(int kind, int frame, int w, int h, string px)
        {
            if (frame < 0) throw new ArgumentOutOfRangeException("frame", frame, "Sprite frame must be >= 0");
            int[] t = Paint("Sprite " + kind + "/" + frame, w, h, px);
            List<int[]> frames;
            if (!spriteTex.TryGetValue(kind, out frames)) spriteTex[kind] = frames = new List<int[]>();
            while (frames.Count <= frame) frames.Add(null);
            frames[frame] = t;
        }

        public Engine(int w, int h)
        {
            W = w; H = h;
            Pixels = new int[w * h];
            for (int i = 0; i < textures.Length; i++) textures[i] = new int[TS * TS];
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
                    if (floor) c = textures[TexFloor][ty * TS + tx];
                    else if (((cx & 3) == 1) && ((cy & 3) == 1))
                    {
                        c = textures[TexLight][ty * TS + tx];
                        f = Math.Max(f, 0.85 * flicker);
                    }
                    else c = textures[TexCeil][ty * TS + tx];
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

                int[] tex = textures[hitc == 'P' ? TexPillar : hitc == 'E' ? TexExit : TexWall];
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
                List<int[]> frames;
                if (!spriteTex.TryGetValue(s.Kind, out frames) || frames.Count == 0) continue;
                int[] tex = frames[((s.Frame % frames.Count) + frames.Count) % frames.Count];
                if (tex == null) continue;

                int screenX = (int)(W / 2 * (1 + tX / tY));
                int size = (int)(H / tY);
                if (size < 1) continue;
                int left = screenX - size / 2, top = horizon - size / 2;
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
                        Pixels[y * W + x] = (c & EMIT) != 0 ? c & 0xFFFFFF : Shade(c, f);
                    }
                }
            }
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

        // ---------- colour helper ----------
        private static int Rgb(int r, int g, int b)
        {
            r = r < 0 ? 0 : r > 255 ? 255 : r;
            g = g < 0 ? 0 : g > 255 ? 255 : g;
            b = b < 0 ? 0 : b > 255 ? 255 : b;
            return (r << 16) | (g << 8) | b;
        }
    }
}
