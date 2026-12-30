# Splash Menu Bar

<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="Splash Menu Bar app icon">
</p>

Watch your local LLM inference live in your menu bar: tok/s, prefill and
cache-hit gauges, TTFT and decode-gap percentiles, thermal state and crash
cards — for [splash](https://github.com/incoai/splash), incoai's local
inference engine on Apple silicon. It keeps `splash serve` alive and can
point your coding harness (Claude Code, Codex, omp, …) at the served model
with one click. Available in 15 languages.

A standalone companion to splash, not part of that project.

Want the same counters in a terminal? [splash-btop](https://github.com/danastott/splash-btop) is a read-only htop-style monitor for the same server, inspired by this app.

[![CI](https://github.com/danastott/splashmenubar/actions/workflows/ci.yml/badge.svg)](https://github.com/danastott/splashmenubar/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Apple%20silicon-black.svg)](https://github.com/incoai/splash)

<p align="center">
  <img src="screenshots/flyout-demo.gif" width="344" alt="The flyout while splash is generating: tok/s, prefill and cache-hit gauges, GPU, CPU and RAM bars, the decode speed graph and load statistics updating live">
</p>

## Why this one

Splash has its own desktop app, and there are other community tools. This one
is built around watching the server:

- **Speed in the menu bar itself** — tok/s while a request decodes and
  progress while it prefills, without opening anything.
- **History, not only the current number** — graphs for decode and prefill
  speed, cache hit, GPU, CPU, RAM, TTFT and inter-token latency.
- **Tells you why it is slow or stopped** — thermal state and chip
  temperature, Low Power Mode, stuck-request warnings and crash cards with
  the server's last output.
- **Works with the server you already run** — it attaches to a `splash serve`
  started in a terminal.
- **Coding harnesses** — writes the config that points Claude Code, Codex,
  omp and others at your local model.
- **Shareable benchmarks** — one click turns your Mac, model and speeds into
  an image.
- Available in 15 languages.

## Share your speed

The Share button at the bottom of the flyout copies or saves a 1200 × 630
image with your chip and memory, the model, decode and prefill speed, TTFT,
cache hit rate and the decode graph. A model served from a local folder is
named by its last path component only.

<p align="center">
  <img src="screenshots/benchmark-card.png" width="600" alt="A benchmark image: Qwen4-35B-A3B on an Apple M4 Max with 64 GB, with decode, prefill, time to first token and cache hit figures above the decode speed graph">
</p>

## Install

With [Homebrew](https://brew.sh):

```sh
brew install danastott/tap/splashmenubar
```

or download [SplashMenuBar.dmg](https://github.com/danastott/splashmenubar/releases/latest/download/SplashMenuBar.dmg), open it, and drag **SplashMenuBar** into **Applications** (the app is unsigned — see the note below).

Newer Homebrew versions refuse to load from a tap you haven't explicitly
trusted. If the install fails with "Refusing to load cask
`danastott/tap/splashmenubar` from untrusted tap `danastott/tap`", trust
the tap first, then retry:

```sh
brew trust danastott/tap
```

(`brew trust --cask danastott/tap/splashmenubar` trusts just this cask.)

To update to a newer release:

```sh
brew update
brew upgrade --cask splashmenubar
```

or press **Update App** on the flyout's update card. For a Homebrew
install, the card runs the same commands; for a DMG install in
`/Applications`, it downloads the new DMG and replaces the copy in place
(the app relaunches afterwards); a DMG copy anywhere else gets a link to
the download instead.

The app is unsigned, so macOS blocks a downloaded copy on its first
launch: right-click SplashMenuBar in `/Applications` → **Open** and
confirm in System Settings → Privacy & Security, or remove the quarantine
flag with `xattr -dr com.apple.quarantine /Applications/SplashMenuBar.app`.

Apple silicon, macOS 13.0 or later. For use on your own machine. Or build
from source: [`make`](#build).

## Requirements

- Apple silicon (M3 or later — splash's own minimum)
- macOS 13.0 (Ventura) or later — the app's own floor; splash's installers
  require macOS 26.4 or later
- [Homebrew](https://brew.sh) — optional: the app uses it to install
  [splash](https://github.com/incoai/splash) on demand (the DMG install
  path works without it), and brew installs update the app through it
- To build from source: the Swift toolchain from Xcode or the Command Line
  Tools (see [Build](#build))

## Screenshots

The flyout while a request is decoding: the tok/s, prefill and cache-hit
gauges, the GPU/CPU/RAM bars, the history graph with its tabs (decode and
prefill speed, cache hit, GPU, CPU, RAM, and the TTFT and ITL medians), the
load rows, today's stats, the Quick settings section (the served model with
Energy mode, Loop adapter, Thinking budget and Free memory now under it) and
the Server section's read-outs. The "external" badge marks a server the app
attached to rather than started itself; for such a server the Last request
section stays hidden, because it is built from the lines splash prints as a
request finishes, which only a server the app started provides.

![The flyout while a request is decoding](screenshots/screenshot-flyout.png)

The Logs dialog — the server channel (the last 400 lines of splash output)
and the app channel (the events the app's own actions log: app launch,
server lifecycle, model downloads, updates).

![The Logs dialog's server channel](screenshots/logs_server.png)

![The Logs dialog's app channel](screenshots/logs_app.png)

The Settings window's tabs: **Model** — the served model, its size on disk,
the model cache and version pinning; **AI harness** — the installed coding
harnesses and Auto Connect; **Server** — the `splash serve` parameters;
**Notifications** — the per-banner notification toggles; **App** — language,
UI refresh, speed graph span, auto-restart, launch options and appearance;
**About** — version, project links and credits.

![The Settings window's Model tab](screenshots/settings_model.png)

![The Settings window's AI harness tab](screenshots/settings_ai_harness.png)

![The Settings window's Server tab](screenshots/settings_server.png)

![The Settings window's Notifications tab](screenshots/settings_notifications.png)

![The Settings window's App tab](screenshots/settings_app.png)

![The Settings window's About tab](screenshots/settings_about.png)

## What it does

- **Install check**: at launch (and whenever you press **Start**) the app
  looks for `splash` on its PATH. If it is missing, it offers to either have
  you install it yourself (**Copy Command** copies `brew install incoai/tap/splash`)
  or let the app run that Homebrew install for you, streaming live output in
  a progress window. If the install goes quiet for 5 minutes (a stalled
  network, or an Xcode license that brew cannot ask for non-interactively)
  it says so and suggests `sudo xcodebuild -license accept`. Once the install
  succeeds, the server starts if you pressed Start (or Start 'splash' server
  on launch is on); otherwise the flyout shows the Get started tip. If
  Homebrew itself is not found, it points you to https://brew.sh.
- **Finds a running splash**: at launch the app looks for a splash server
  that is already running — on the configured port, or on any port a splash
  process is listening on (located with `lsof`/`ps`, confirmed via `/status`)
  — and attaches to it. While none is connected it keeps checking every 5 s,
  so a `splash serve` started later in a terminal is picked up automatically.
  Stop and Restart act on that server's port.
- **Start on launch (opt-in)**: if no splash is running at launch and
  **Start 'splash' server on launch** is on in Settings, the app launches
  `splash serve` with the configured parameters. It is off by default: the
  flyout shows a **Get started** tip instead (pick a model in Settings, then
  press Start), and on the very first launch it opens the flyout so the tip
  is seen.
- **Start / Stop / Restart**: the flyout's icon buttons switch between a
  green ▶ **Start** and a red ■ **Stop** depending on whether a server is
  actually serving the configured port. Stop, Restart and Quit (⏻) ask for
  confirmation first. **Stop** shuts the server down even when it was started
  outside the app: it locates the splash server listening on the port plus
  its `serve-native` engine, SIGTERMs both, then SIGKILLs after 5 s. A
  process on the port that is not splash is never touched, and a `/status`
  reply that is not splash's is not mistaken for a running server. If the
  server dies on its own the flyout shows a crash card (how it died, plus its
  last output lines) and offers to start it again — or, with **Auto-restart**
  on in Settings, starts it again automatically after a moment: up to 3
  consecutive crashes, then it gives up (pressing Start resets the count; a
  Stop always cancels a pending restart). Quitting the app asks first: while
  its own server is running, the dialog offers **Quit, Stop Server** (the
  default; stops the server and its engine, waiting up to 3 s so nothing is
  left holding the model) or **Quit, Leave Server Running** — the server is
  then left running, reparented to launchd, and the next start adopts it on
  the configured port. An externally started server is left running either
  way.
- **Pin**: the pin icon in the flyout's header keeps the flyout open: clicking
  elsewhere, pressing Esc, clicking the menu bar item or using its buttons no
  longer closes it until you click the pin again to unpin it. While pinned you
  can drag it anywhere on screen by its top edge (the pointer turns into a
  hand there); unpinning snaps it back under the menu bar item. The pin state
  and the pinned position persist across app restarts: a pinned flyout comes
  back pinned where you left it (or under the menu bar item if that spot is no
  longer on any screen).
- **Startup progress**: until splash reports Ready, the flyout shows a
  *Starting up* card: the current stage (preparing, downloading `owner/repo`,
  loading weights, starting the server), a progress bar with size, speed and
  time left while the model downloads, elapsed time, and the latest line
  splash printed. The menu bar reads `● 42%` during a download, the dot is
  yellow while starting up, green once serving with no requests yet (the
  flyout's status dot uses the same colors), and its tooltip names the stage.
  If splash exits, the flyout shows its last output line.
- **Live metrics** from the server's `GET /status` endpoint, polled every
  2 s by default (configurable):
  - **tok/s gauge** (live decode batch, falling back to the lifetime decode
    speed and the last log-parsed request; the ring auto-scales — full ring
    = a round number at or above the highest tok/s in the graph's window,
    the graph's top gridline), a **prefill gauge** (the running prefill
    batch's tok/s, falling back to the lifetime prefill speed; full ring =
    500 tok/s) and a **cache-hit gauge**: the lifetime KV hit rate —
    the share of prompt tokens served from the cache instead of being
    prefilled again (the per-request figure is LAST REQUEST → "Input / cached")
  - **history graph** (sampled from the polled status) with a tab per
    metric: **Decode** and **Prefill** speed in tok/s (sampled only while a
    request is generating or prefilling), **Cache** hit rate, **GPU**,
    **CPU** and **RAM** in percent (one sample per poll, fixed 0–100 axis),
    and the server's **TTFT** and **ITL** medians (p50) in ms (one sample
    per poll). The tok/s and latency tabs autoscale their 0-based Y axis to
    round steps; every tab has a dotted average line, the span is the
    Speed graph span setting, and the selected tab is remembered while the
    app runs
  - load: completed/cancelled/failed requests, TTFT p50/p95, prefill and
    decode speed, total output, active requests (decode/prefill/queued),
    the whole Mac's memory (the "RAM" bar), the splash server's own
    memory ("splash (server)"), uptime, thermal state, and the chip
    temperature (the hottest Apple silicon die sensor, read through IOKit's
    HID event system; shown in °F or °C per System Settings › General ›
    Language & Region)
  - **decode gap (p50 / p95)**: engine-caused pauses between output tokens
    — time generated tokens waited on the engine (e.g. prompt context read
    back from the SSD cache) as distinct from ITL, the model's own step
    time. Higher means the engine is stalling generation. Shown only while
    the server reports it (splash 1.7.0+)
  - **SSD cache**: used/limit of the persistent SSD cache,
    "writes gated" (orange) while splash pauses cache writes, and
    "off · reason" (orange) when the engine turned the SSD cache off at a
    start that asked for it (splash 1.7.1+); the tooltip adds the cache's
    write rate (last hour/day) and its SSD reads since startup
  - **SSD reads**: bytes read from the SSD cache since the server started
    (spilled prompt context and streamed model weights; splash 1.7.1+),
    shown only while the server is actually reading from the SSD — e.g. a
    model whose experts stream from disk on a low-memory Mac
  - **Quick settings**: a section of its own, above Server, with the
    **Model** menu and the controls that change how the server runs —
    Energy mode, Loop adapter, Thinking budget and Free memory now.
    Collapse it with its chevron, or hide it in Settings → App → Flyout
    sections; the Server section below keeps the read-only rows (input
    types, ANE, strict thinking, memory fits, SSD cache, health, weights).
    With no server running — stopped, or crashed on a start — it still
    offers the Model menu, Energy mode, Thinking budget and, for a
    Qwen4-35B-A3B model, Loop adapter, so the next Start can be set
    before pressing it: a pick is just saved, with no restart to ask
    about. Free memory now needs a running server
  - **Energy mode**: the share of the time the engine keeps the GPU at
    work, as the server reports it, and a menu that changes it live —
    High Performance (100%), Balanced (75%) or Power Saver (50%), the
    share that is none of those reading as its own percentage. With no
    server it shows the saved share, the next Start's. The pick
    goes to the server straight away (`POST /v1/gpu-share`), no restart,
    and is saved so the next start keeps it; a share the server refuses
    leaves the settings alone (splash 1.8.1+, and only while the server
    reports a share — an older one shows nothing here). Settings →
    Energy mode is the start-time value
  - **Free memory now**: asks the server to release the model weights
    from memory straight away, instead of waiting for its idle release,
    and says inline what happened — released, or that a request is
    running so the weights stay. Shown only while the server is up and
    its weights are loaded
  - **Loop adapter**: Off, Two passes, Three passes or Custom… — the
    looped Qwen4-35B-A3B the server runs (Settings → Loop adapter).
    Picking one restarts the server with it, after asking first; shown
    only for a Qwen4-35B-A3B model, the only family that takes one. On
    any other model the start leaves a saved adapter off, so the server
    starts without it instead of refusing the start; the choice is kept
    and applies again when you switch back to Qwen4-35B-A3B
  - **Thinking budget**: No cap, 1,024, 4,096, 16,384 tokens or
    Custom… — the cap on a request's thinking (Settings → Thinking
    budget). Picking one restarts the server with it, after asking
    first; shown only on splash 1.7.2+, which knows the flag (the
    installed one, while no server runs)
  - **Strict thinking**: the strict-thinking mode the server reports in
    effect — auto (holds only the requests that offer tools, an agent's
    turns) or on (holds every thinking request); shown only while the
    server reports one (splash 1.8.1+)
  - **Memory fits**: how many requests this Mac's memory runs at once at
    typical contexts (e.g. `12 x 4K · 6 x 16K · 3 x 32K`), shown only when
    that is fewer than the concurrency limit — the rest wait for memory;
    the tooltip names what fits more (State format bf16, a smaller Max
    context, Language only; splash 1.9.0+)
  - **prefill progress**: while a request is in its prompt phase,
    `prompt_processed / prompt_tokens` from `active_requests` with an
    estimated time left (remaining tokens ÷ current prefill speed)
  - **server memory**: `memory_actual.current_bytes` from the endpoint,
    with the peak since the server started when it's higher
  - **engine health**: the app's child is the Python wrapper; if the
    `serve-native` engine under it crashes, the wrapper restarts it and the
    server stays "up" from the app's point of view. The flyout therefore
    shows a warning card when `/status` reports the engine recovering,
    having restarted, or Metal being unhealthy (`transport.recovering`,
    `transport.restarts`, `metal.healthy`, failure counters)
  - **memory pressure**: the Mac's memory pressure as seen by the server
    (`memory_pressure`) colors the RAM load bar — green = normal,
    yellow = warning, red = critical (orange until the first status
    arrives; a user-picked bar color, if any, shows while the pressure is
    normal). The raw state wobbles around its threshold, so a new color
    takes effect only after two consecutive polls reporting it
- **Last request** detail (from splash's stdout lines): output, input/cached,
  TTFT, tok/cycle. Shown only once a request has finished — an adopted
  (external) server has no log for the app to parse, and `/status` carries
  no per-request record. The flyout's **Model** row and Settings'
  "Downloaded · N on disk" line are links that open the model's folder in
  the Hugging Face cache in Finder.
- **Crash card**: when splash exits, the flyout shows how it died — "exited
  with code N" or "killed by signal N" — and its last output lines (a
  Python traceback is multi-line), selectable for copying. A macOS
  notification ("splash exited", with a **Start splash** action) is posted
  too, unless an auto-restart is about to happen. Other banners: **Model
  ready** (when a startup that actually downloaded files reports Ready),
  **Thermal: serious / critical** (on each crossing into a hot state),
  **splash released the model** (when the server frees the weights from
  memory after idleness), and **Request finished** (when a request that ran
  at least 10 seconds ends; clicking it reopens the flyout). Each banner
  has its own toggle on the Settings **Notifications** tab (stored as the
  `notifications` map) — all on by default, **Request finished** off.
  If a *non-splash* service holds the port, the
  child dies with "address in use" and the flyout instead shows an orange
  **port in use** card — "Something else (not splash) is serving port N…
  Stop that service — or change the port in Settings — then press Start."
- **Server version**: hovering the menu bar item — or the flyout header's
  "Splash" status and name — shows the version of the splash server that is
  serving — read from the install the server process
  was launched out of (the version in its Homebrew Cellar path, or the
  install's own `bin/splash --version`), so it stays correct after a
  `brew upgrade` replaces or removes that install. If the server's install
  can't be identified, the PATH's `splash --version` answers instead; with
  no server serving, the tooltip is just "Splash".
- **Update check**: at launch, each time a server starts, and every
  4 hours while the app runs, the app fetches the newest splash release
  (the GitHub release the Homebrew formula tracks) and compares it with
  the `splash` installed on the PATH. When a
  newer one exists, the flyout shows an update card — "splash X.Y.Z
  available" (installed version underneath) with an **Update Splash**
  button asks for confirmation, then runs
  `brew upgrade incoai/tap/splash` in the same progress window as the
  install. Once the upgrade succeeds and a server is running, the app asks
  whether to restart it — a running server keeps using the old binary until
  it is restarted (a stopped server picks the new version up on Start).
- **App update check**: at launch and every 4 hours while the app
  runs, the app fetches its newest GitHub release and, when one is newer
  than the running version, the flyout shows
  an update card — "Splash Menu Bar X.Y.Z available" (installed version
  underneath) with an **Update App** button. The button asks for
  confirmation, then runs `brew tap danastott/tap`, `brew trust danastott/tap`,
  `brew update` and
  `brew upgrade --cask splashmenubar` in the same progress window. If Homebrew
  refuses to load the cask from an untrusted tap, the window shows the
  `brew trust` command to run in a terminal first. Once
  the upgrade succeeds, the app asks whether to relaunch onto the new
  version. A copy that wasn't installed through Homebrew is pointed at
  `brew install danastott/tap/splashmenubar` instead.
- **AI harness Auto Connect**: the **AI harness** field in Settings lists
  every supported coding harness (Claude Code, Codex, pi, omp, Hermes,
  OpenCode, Copilot CLI, Droid, Grok Build, Kilo, Kimi Code, Mastra Code,
  Qwen Code) — the installed ones show where each points, the rest are
  marked not installed; **Auto Connect** writes the harness's own
  configuration persistently, so it calls the served splash model from a
  terminal — everything else in that file is preserved. For pi, every
  reasoning effort the server reports for the model (`/v1/models`,
  splash 1.9.0+) is offered in its thinking levels.
- **Manage models**: the **Model cache** field in Settings opens a window
  over the Hugging Face cache — the repositories and their versions, with
  sizes — where new models (or a specific revision) are downloaded with
  streamed progress, and versions or whole repositories are removed, freeing
  the disk no remaining version references. Its built-in model list (used
  when no splash is installed) includes Mistral 5 Nano (text and images;
  splash 1.9.3+).
- **Stuck request detection**: while a request is in flight, its progress —
  prompt tokens processed plus tokens generated, summed over the active
  requests — is checked against the last poll. If it stops moving for a
  minute (or the server stops answering `/status` altogether), the flyout
  shows an orange "Request appears stuck" card and a notification; it clears
  when progress resumes or the request finishes. The clock is held while the
  weights are being restored from memory or the engine is recovering, and the
  engine card takes precedence over the stuck card.
- **Recent requests**: the **Requests** row in the flyout's TODAY section
  opens a window with the newest 200 finished requests from the server's
  log — time, input, cached, output, TTFT, tok/s. An adopted (external)
  server has no log for the app to parse, so its window shows an empty
  state saying so.
- **Logs**: the scroll icon in the flyout's footer opens a window with
  the app's and the server's log channels — both in memory, the app keeps
  no log files: the server channel is the last 400 lines of splash output
  captured while the app runs the server, the app channel is the events
  the app's own actions log — app launch (with the app's version), server
  start/stop/restart and crashes, model downloads and removals, update
  checks and updates. A text filter, category filters (requests,
  warnings & errors, memory), follow-tail, and copy/export of the filtered
  lines. A server started outside the app has no log for the app to read,
  so the window says so instead of showing an empty box.

- **Benchmark image**: the share icon in the flyout's footer copies or
  saves an image of your Mac, the model, its speeds and the decode graph
  (see [Share your speed](#share-your-speed)). The decode figure is the
  average of the graphed samples, or the server's average since it started
  when there are none; a reduced GPU share or Low Power Mode is noted on
  the image. The button stays disabled until there is a speed to show.

- **Low Power Mode note**: while macOS's Low Power Mode is on (it caps the
  CPU and GPU), a one-line "Low Power Mode is on — expect slower decode"
  appears under the gauges, so a speed drop is explained, not just visible.
- The status bar item shows the live tok/s while decoding, e.g. `▣ 78.5 t/s`; while a prompt is prefilling (and nothing is decoding) it shows the prompt progress instead, e.g. `▣ ◐ 46%`; when the server is idle it shows a green ●.

## Languages

The UI is available in 15 languages: English, German, French, Italian,
Spanish, Portuguese (Brazil), Portuguese (Portugal), Dutch, Polish,
Turkish, Russian, Simplified Chinese, Traditional Chinese, Japanese and
Korean. By default it follows the computer's language (System Settings →
General → Language & Region) and falls back to English when the system
language isn't supported; Settings → App → Language picks another one
(saving it relaunches the app, since macOS applies the language at launch).

## Build

```sh
make          # builds SplashMenuBar.app (needs the Xcode/CLT Swift toolchain)
make run      # builds and launches
make test     # runs the unit tests (XCTest; needs a full Xcode, not just the CLT)
make version VERSION=1.1.1   # sets the app version in Info.plist (build = 111)
make release  # zips the .app as SplashMenuBar-<version>.zip and builds the .dmg, printing their sha256
make dmg      # builds SplashMenuBar-<version>.dmg and the versionless SplashMenuBar.dmg alias
make clean
```

## Releasing

The Homebrew Cask in [danastott/homebrew-tap](https://github.com/danastott/homebrew-tap) (`Casks/splashmenubar.rb`) and the app's own update check both read this repository's GitHub releases, so a release is:

1. Bump and commit the version: `make version VERSION=1.1.1` (commit message "Splash Menu Bar: release 1.1.1").
2. `make release` — builds, zips the app as `SplashMenuBar-1.1.1.zip`, builds `SplashMenuBar-1.1.1.dmg` (plus the versionless `SplashMenuBar.dmg` alias the README links to), and prints their sha256.
3. Update the cask in the tap — `version` and `sha256` (the zip's) — and push. Before step 4, so the cask already has the new version by the time the app's update card can point at it.
4. Create the release with the zip and both dmg names, and note what's new:
   ```sh
   gh release create v1.1.1 SplashMenuBar-1.1.1.zip SplashMenuBar-1.1.1.dmg SplashMenuBar.dmg --title "Splash Menu Bar 1.1.1"
   ```
   (open the release on GitHub afterwards to edit the notes)

## Settings

Open the gear icon in the flyout (or press ⌘, after focusing it). The dialog
edits the full `splash serve` command line, persisted to
`~/.splashmenubar.json`; saving restarts the server:

| Field | Flag | Notes |
|---|---|---|
| Model | `--model` | drop-down of splash's suggested models (read from `suggested-models.tsv` shipped with the installed splash, so the list tracks splash's releases; a built-in table is the fallback), grouped into Downloaded (with size on disk) and Not downloaded (with download size); a one-line description and, for models that outgrow the machine, a "needs about N GB of RAM" warning; **Custom…** takes any `OWNER/REPO[:VARIANT]` |
| Port | `--port` | e.g. `8000` |
| Max memory | `--max-memory` | e.g. `28G` (blank = auto) |
| Idle release | `--idle-release` | e.g. `off` (blank = default 10m) |
| Stop grace | `--shutdown-timeout` | seconds in-flight requests get to finish after a stop (splash 1.7.4+); `0` (stop at once; splash 1.8.2+ — an older or unknown version omits the flag and keeps the 5 s default) to `15`, `5` (default) omits the flag |
| Max context | `--max-context` | e.g. `100K` (blank = auto) |
| KV format | `--kv-format` | `int8` (default), `bf16`, `nvfp4` — Qwen4-35B-A3B's 4-bit KV, in about 0.58 times int8's memory (splash 1.8.0+), or `q4_gs32_zpf16` — Muse Glimmer 1.5's 4-bit KV, 39% less memory per token across its 13 full-attention layers (splash 1.9.1+; its sliding-window layers stay BF16, so a short chat can use more memory than int8). Other models refuse the 4-bit formats, so the flag is left off for them, and `q4_gs32_zpf16` is also left off on an older or unknown splash |
| State format | `--state-format` | `fp32` (default) or `bf16`; bf16 halves each state, so more requests fit at once (Muse Glimmer keeps no recurrent state, so it changes only its draft's) |
| Max cache disk | `--max-cache-disk` | e.g. `16G`; `0` turns it off (blank = auto) |
| Language only | `--language-only` | skip vision: image, PDF and video input are refused |
| Disable Neural Engine | `--disable-ane` | prefill on GPU alone |
| Persistent cache | `--persistent-cache` | keep the SSD cache across restarts |
| Cache history spacing | `--cache-history-spacing` | SSD-cache checkpoint spacing for a conversation's earlier turns (splash 1.7.5+); e.g. `4K` (blank = 8K) |
| PLE file cache | `--ple-file-cache` | Off, Auto or On (splash 1.8.0+ on; Off and Auto 1.8.1+): on reads an MLX checkpoint's streamed PLE table's scales and biases through the macOS file cache while the Mac has room for their pages. Omitting the flag means the server's default — Auto on splash 1.8.1+; Off emits `--ple-file-cache off` explicitly |
| Finish thinking | `--strict-thinking` | Off, Auto or On: never end a reply while the model is still thinking (splash 1.7.8+; the Off and Auto values 1.8.1+). Auto holds only the requests that offer tools, an agent's turns; On holds every thinking request — the bare flag, which splash 1.7.8+ already knows |
| Thinking budget | `--thinking-token-budget` | the most thinking tokens a request may spend before splash closes its thinking and the model answers with what is left of the output limit (splash 1.7.2+): No cap (default), 1,024, 4,096 or 16,384 tokens, or Custom… for any positive count. It is the budget a Chat Completions or Responses request that sets no `thinking_token_budget` of its own gets, and the one adaptive thinking (`thinking: {"type": "adaptive"}`) gets; a Messages request with enabled thinking keeps its own `budget_tokens`, and text completions refuse a budget with 400. An older or unknown version omits the flag |
| Expert file cache | `--expert-file-cache on` | let macOS cache the expert reads of a model that streams experts from the SSD during decode (splash 1.9.1+; off by default, which omits the flag). Repeated reads can be faster, but a miss can take longer; the cached pages count toward system memory outside Max memory and macOS reclaims them under pressure |
| Draft model | `--draft-model` | the speculative-decoding draft, a Hub repository or local directory, in place of the family's default (splash 1.9.1+); e.g. `meta-models/Muse-Glimmer-1.5-30B-INT4-assistant`, Muse Glimmer's packed INT4 assistant (its default is the BF16 one); blank = the default |
| Loop adapter | `--loop-adapter` | Off, Two passes, Three passes or Custom… — a looped Qwen4-35B-A3B, whose middle layers 12 to 27 run again for each token: Two passes and Three passes are the published adapters (`sliderforthewin/Looped-Qwen4-35B-A3B:mlx/default_t2` and `:mlx/default_t3`), and Custom… takes another adapter's folder, local or `OWNER/REPO:FOLDER` (splash 1.7.7+; Hub 1.7.8+). On a 32-core M5 Max with the MLX 4-bit model that measured 230 tok/s plain, 178 with two passes and 137 with three, three passes taking about 1.8 times the KV and state per token. Qwen4-35B-A3B only: on another family the flag is left off and the server starts without it, and the saved choice applies again when you switch back |
| LoRA adapter directory | `--lora` | a local PEFT LoRA adapter directory for a Hub or local model, applied at runtime without changing its weights (splash 1.8.1+); not supported on an oQh checkpoint, which splash refuses to start with it; blank = none |
| Concurrency limit | `--max-concurrent-requests` | `1`–`64` (`4` (default) omits the flag). Above 8 needs splash 1.9.0+: an older or unknown version is capped at 8. The picker offers 32, 48 and 64 only on a Mac with more than 36 GB of memory (each lane costs memory); a saved value it doesn't list stays selectable |
| Prompt step time | `--decode-gap` | milliseconds, `1`–`30000`, the longest a prompt's prefill step runs while other requests generate, and the longest a generation step beside it may take (splash 1.9.0+; blank = the server's 500 ms default, which omits the flag; an older or unknown version omits it too). Lower keeps other answers' output smoother and slows prompts; higher the reverse |
| Energy mode | `--gpu-share` | the share of the time the engine keeps the GPU at work (splash 1.8.1+): Server default and High Performance (100%) omit the flag — the server's default is 100 — Balanced (75%) and Power Saver (50%) pass `--gpu-share`; below 100% the GPU draws less power while answers come slower |
| Sampling defaults | `--sampling-default` | `NAME=VALUE` pairs for requests that set none, e.g. `temperature=0.7 top_p=0.9` (blank = the model's published sampling) |
| Activations | `--activations` | the model's own default (`auto`, omits the flag) or `bf16`; on splash 1.7.4+ Inkling-2 models default to `bf16`, and other models round activations to 8 bits where the GPU multiplies them twice as fast (M5 and later) — while reading prompts and, for some Muse Glimmer files, while writing. splash 1.9.2+ does this for Qwen4-35B-A3B and Muse Glimmer 1.5 too (1.9.1 kept them on `bf16`) and rounds more than 1.9.1 did; `bf16` turns it off and takes back the larger Max context that 1.9.2 can refuse at the very limit of what the Mac holds |
| Verify rows | `--verify-rows` | `auto` (default, omits the flag) or `all` |
| Cached states | `--cached-states` | `int8` (default, omits the flag) or `exact` |
| Weights | `--weights` | `original` (default, omits the flag) or `auto` (reduces memory use for supported weights; splash 1.7.4+, and changing it starts the persistent SSD cache cold once) |
| Recalibrate Neural Engine | `--recalibrate-ane` | off by default (which omits the flag); recalibrates the Neural Engine's share of long prompts at every start; unavailable while the Neural Engine is disabled |
| Pin model version | `--revision` | off by default, when splash follows the repository's default branch; on, splash starts with `--revision` set to the commit of the model's newest complete snapshot in the Hugging Face cache, so a new commit upstream is not re-downloaded over the copy on disk. With no complete copy cached there is no version to pin, so the first start downloads as usual. With splash 1.7.3, a text-only Inkling-2-Mini install takes its vision tower in at the next online start; a `--revision`-pinned start asks the Hub for the commit's listing until it has it |

Blank optional fields and default pickers omit the flag entirely.

Downloaded models are found in the Hugging Face cache (`HF_HUB_CACHE`, else
`HF_HOME/hub`, else `~/.cache/huggingface/hub`), where splash downloads them.
Other GGUF variants of the supported repos found there are listed too.

**Model cache** opens **Manage models**: the cache's repositories with their
total size and version count, and per repository each version — the commit
("current" when it is the repository's default branch), when it was fetched,
its size, and the complete variants it holds — plus a download field (a new
`OWNER/REPO` and an optional revision — or an `OWNER/REPO:VARIANT`, which
fetches just that GGUF variant plus the vision projectors instead of the
whole repo — run with splash's bundled Python, its output streamed into the
window) and remove actions: one version (the blobs
only it references are deleted, and the repository's `main` ref re-points at
the newest remaining snapshot — or is removed with the last version) or the
whole repository.

**AI harness** lists every supported coding harness — Claude Code, Codex,
pi, omp, Hermes, OpenCode, Copilot CLI, Droid, Grok Build, Kilo, Kimi
Code, Mastra Code, Qwen Code — and picks one. The installed ones (binary
on the app's PATH) show where they point now: connected to this splash
server, at another URL, not configured, or an unreadable config; the rest
are marked not installed, and Auto Connect is enabled for them once their
binary is installed. **Auto Connect** writes the
harness's own persistent configuration (e.g. `~/.codex/config.toml`,
`~/.claude/settings.json`, `~/.omp/agent/models.yml`,
`~/.copilot/providers.json`, `~/.qwen/settings.json`, `~/.kimi/config.toml`,
`~/.grok/config.toml`, `~/.config/kilo/kilo.json`) to the server that is
serving now — the served model's name, its context window and input
modalities, under the `local` key (splash's server asks for no key).
Providers and settings the app doesn't manage are preserved; the harness
gets the provider name splash's own launcher uses (`splash` on port 8000,
`splash-<port>` otherwise) and a reconnect replaces the stale entry, so a
harness points at one server. Hermes gets one profile per server (created
with `hermes profile create` when missing). Start the harness in a new
session after connecting. For Codex on splash 1.9.2+ with a context of
200,000 tokens or more, Auto Connect also writes
`capabilities = { remote_compaction = "v2" }` in the provider table, as
splash's own `splash codex` launcher does, so Codex compacts from the
cached conversation instead of the server reading it again; reconnect after
a downgrade to splash 1.9.1 or older removes it. (Harnesses with no persistent custom-provider
config — Cursor Agent CLI, Devin, Qoder, Antigravity — aren't supported:
their models run through the vendor's cloud or a wizard-managed catalog.)

Below the splash options, **UI refresh** sets how often the app polls
`/status` to update the flyout and menu bar: 500 ms, 1 s, 2 s (default), 5 s
or 10 s. It is stored in the same file as `refreshInterval`; changing only
this does not restart the server. **Speed graph span** sets how much history
the graph tabs show: 1, 3, 5 (default), 10, 15 or 30 min, stored as
`graphMinutes`. The samples kept are the span divided by the UI refresh
interval: the Decode and Prefill tabs only sample while a request is
generating or prefilling, so for them it is minutes of generation, and the
other tabs take a sample every poll. It also does not restart the server.
**Auto-restart**
(stored as `autoRestart`) restarts the server automatically if it exits on its
own — up to 3 consecutive crashes before giving up; changing only this does
not restart the server. **Start 'splash' server on launch** (stored as
`startServerOnLaunch`, off by default) starts splash whenever the app
launches. **Launch at login** (stored as `launchAtLogin`) registers
the app as a system login item (System Settings › General › Login Items), so
it starts when you log in — and the splash server too, with Start server on
launch on; a registration failure is
reported and not saved. The **Notifications** tab (stored as the
`notifications` map) switches each banner individually: **Request finished**
(a request that ran at least 10 seconds ends — TTFT plus decode time, so a
long prompt that answered briefly still counts — with its output tokens and
decode speed; only a server the app started has a log to read, and clicking
the banner reopens the flyout), **Request appears stuck** (no progress for a
minute), **Model ready** (a downloaded model is loaded and serving),
**Thermal warnings** (serious or critical), **splash released the model**
(weights freed after idleness) and **splash exited**. All are on by default
except **Request finished**, which is off. **Appearance** (stored as
`theme`) picks the UI's color scheme — System, Light or Dark — for the
flyout and every window.
**Reset to defaults** in the footer puts every field
back to its default (blank = splash's own default for that flag); nothing is
saved until you press Save.

**Gauge colors**: right-click any ring (tok/s, prefill, cache-hit), any load
bar (GPU, CPU, RAM) or any graph tab (Decode, Prefill, Cache, GPU, CPU,
RAM, TTFT, ITL) and choose **Color…** to
open the system color panel for that element — it updates the gauge as you
pick, and the choice persists in the same file (`gaugeColors`). (A color
well cannot sit inside a context menu on macOS, hence the panel.) The Mac
RAM bar shows its pressure color (yellow/red) instead of a picked color
while the server reports warning or critical memory pressure.

Every element in the flyout and the Settings window carries hover text
explaining it.

`splash` is resolved from `PATH`; since apps launched from Finder get a
minimal PATH, `/opt/homebrew/bin`, `/usr/local/bin`, and `~/.local/bin` are
prepended automatically.

## How it works

- `SplashProcess` owns the `splash serve` child process, reads stdout/stderr
  on dedicated threads (blocking `availableData` loops) and dispatches
  complete lines to the main thread. `SplashParser` turns lines into events
  (Started/Done requests, thermal transitions, the Ready line, weights load,
  and startup stages). Lines are split on `\r` as well as `\n` so download
  progress bars come through, and the child gets `TQDM_POSITION=-1`, which
  makes huggingface_hub draw its byte-level bars even though stderr is not a
  TTY.
- `StatusClient` polls `http://127.0.0.1:<port>/status` every 2 s through a
  small `URLProtocol` that opens the loopback socket directly, so system
  proxy settings (including PAC configs that route 127.0.0.1) cannot
  intercept the poll; a single failed poll does not flip the ready state —
  two consecutive failures do. The same port probe classifies what answers
  on the port (splash, another service, or nothing), which is what drives
  adoption and the "port in use" card. `MetricsStore` merges the polled
  snapshot with the log-derived per-request data into one `@Published`
  state.
- The flyout is a borderless, non-activating `NSPanel` positioned just below
  the menu bar on the status item's screen, clamped inside the screen (the
  body scrolls and the control bar stays pinned when it cannot fit). It
  dismisses on outside click, Escape, or clicking the status item again.

## Notes

- The app is unsigned; open it with `make run` or by double-clicking
  `SplashMenuBar.app` on your own machine.
- While a request is in flight the last completed values stay on screen;
  endpoint metrics update every 2 s.

## Credits & Acknowledgements

- [IncoAI](https://github.com/incoai) for creating and open-sourcing the
  high-performance [Splash inference engine](https://github.com/incoai/splash)

## License

Apache License 2.0 — the full legal text is in [LICENSE](LICENSE).
