# Frame Ferry

<img src="extension/icons/128.png" width="72" alt="Frame Ferry icon">

**Send browser videos to mpv. Keep your place.**

Click **Continue in mpv** on any video and it opens in mpv at the same position. Includes timeline previews, SponsorBlock and YouTube quality recovery. Uses its own mpv config, so your normal mpv setup is untouched.

<img src="docs/popup.png" width="358" alt="Frame Ferry popup">

## Install

Linux with Helium, Chromium, Chrome or Brave. Needs mpv 0.41+, yt-dlp, Python 3.10+, Deno 2+ and Git.

```sh
git clone https://github.com/zenworr/frame-ferry.git
cd frame-ferry
./scripts/install-mpv-ui.sh
./scripts/install-mpv-sponsorblock.sh
./scripts/install.sh --browser helium
python3 scripts/doctor --browser helium
```

Then open your browser's Extensions page, turn on **Developer mode**, choose **Load unpacked** and select `~/.local/share/frameferry/extension`.

Open a video and click **Continue in mpv** (or press **Alt+Shift+M**).

## mpv controls

| Key | Action |
| --- | --- |
| Right-click | Pause / resume |
| `F2` | Change resolution limit |
| `Ctrl+r` | Retry YouTube at the current position |
| `Ctrl+b` | Back to the browser |
| `Alt+q` | Fast lower-quality YouTube fallback |
| `Alt+s` | Toggle sponsor skipping |
| `Ctrl+h` | Change hardware decoding |

## Update or remove

Update: `git pull`, rerun the three install scripts, reload the extension.
Remove: `./scripts/install.sh --uninstall`, then remove the extension in the browser.

## More

[User guide and settings](docs/guide.md) · [Development](docs/development.md) · [Security](SECURITY.md)

No telemetry. MIT licensed; bundled components have their own [licenses](THIRD_PARTY.md).
