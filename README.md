# ABLRooms

A Backrooms-style first-person explorer written in OpenEdge ABL.

![ABLRooms: an entity has spotted the player](docs/screenshot.png)

You wander endless yellow-green rooms looking for the exit, while dark figures roam the level and chase you when they see you. The game logic, level generation, sprites and textures are all ABL. A small .NET assembly only draws the frames and reads the keyboard.

## Requirements

- Windows
- OpenEdge 12.2 GUI client with the .NET bridge (`prowin.exe` or `prowin32.exe`).
- .NET Framework 4.x. `build.bat` uses its `csc.exe` (`%WINDIR%\Microsoft.NET\Framework\v4.0.30319`).

## Running

1. Edit `startup.bat` and set `DLC` to your OpenEdge install folder.
2. Run `startup.bat`.

If `bin\ABLRooms.dll` is missing, `startup.bat` builds it first with `build.bat`. Run `build.bat` yourself after changing `src\ABLRooms.cs`.

The DLL is built for AnyCPU, so the same file works with the 32-bit and the 64-bit client.

## Controls

| Key | Action |
| --- | --- |
| `W` / `S` or `Up` / `Down` | Move forward / back |
| `A` / `D` | Strafe left / right |
| `Left` / `Right` | Turn |
| `Shift` | Run |
| `M` | Toggle map |
| `Esc` | Quit |

## Gameplay

- Each level is a 48 x 48 grid of rooms with random walls, doorways and pillars. The exit door is on the far east wall.
- Reach the exit to go to the next level. Each level adds one more entity, up to 10.
- An entity chases you when you are within 9 cells and it has line of sight. It walks slower than you run, so you can escape.
- If an entity catches you, the level restarts.

## How it works

`ABLRooms.p` drives the game from a `System.Windows.Forms.Timer` tick: it reads input, moves the player and the entities, checks collisions and the exit, and updates the HUD. At the end of each tick it asks the engine to render a frame.

`src/ABLRooms.cs` builds `bin/ABLRooms.dll`, a software raycaster (320 x 200, scaled 3x). It draws textured walls, floor and ceiling, fog, fluorescent flicker, sprites and the map overlay. It has no game logic and no art of its own.

### Art

All art is defined in ABL and sent to the engine once, at startup (`LoadArt`):

- **Sprites** are ASCII pixel art, 64 x 64, one symbol per pixel. `DefinePalette` maps each symbol to a colour, a random noise range and a glow flag (glowing pixels ignore fog). Unknown symbols are transparent.
- **Textures** are painted procedurally by the `Paint*` procedures, so stains, noise and carpet blots change on every run. The EXIT sign is drawn with `System.Drawing` from ABL. Each texture goes to the engine as 4096 comma-separated RGB integers.

Generating the textures adds about half a second to startup. It does not affect the frame rate.

### Engine API (`ABLRooms.GameForm`)

| Method | Purpose |
| --- | --- |
| `SetMap(width, height, cells)` | Level layout: `#` wall, `P` pillar, `E` exit, `.` floor |
| `SetPaletteColor(symbol, r, g, b, noise, glow)` | Defines a sprite palette symbol |
| `LoadSprite(kind, frame, width, height, pixels)` | Loads one sprite frame from palette symbols |
| `LoadTexture(slot, csv)` | Loads a 64 x 64 texture (slots: wall, pillar, exit, floor, ceiling, light) |
| `ClearSprites()` / `AddSprite(x, y, kind, frame)` | Sprites to draw in the next frame |
| `SetHud(text)` / `SetBanner(text, alpha)` | On-screen text |
| `ShowMap` | Shows the map overlay |
| `IsDown(key)` / `WasPressed(key)` | Keyboard state by Windows virtual key code |
| `RenderFrame(x, y, angle, bob)` | Renders and shows a frame |

## Project layout

```
ABLRooms.p        game: logic, level generation, sprites, textures
src/ABLRooms.cs   render engine (.NET)
bin/              compiled ABLRooms.dll and assemblies.xml
docs/             README screenshot
ico/isi.ico       window icon, embedded in the DLL
build.bat         compiles the DLL
startup.bat       launches the game
```
