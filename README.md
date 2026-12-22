# Camera (Mac)
Native Mac camera app. Photos and videos are saved in `~/Pictures/Camera` and added to the Photos app (can be turned off under the gear). The in-app trash removes only the folder copy.

## Download
Needs an Apple silicon Mac (M1 or newer) with macOS 14 or later (tested on macOS 27).

1. Download `Camera.zip` from the [latest release](https://github.com/arshadismyname29-ctrl/MacCamera/releases/latest) and unzip it.
2. Move `Camera.app` to your Applications folder and open it.
3. The app isn't notarized by Apple, so macOS blocks it the first time. Go to System Settings > Privacy & Security and click **Open Anyway**.
4. Allow the camera, and the microphone and Photos when asked.

## Features
Photo, video and portrait (background blur) modes, 8 filters, brightness, zoom to 5x, 4:3 / 1:1 / 9:16 shapes, timer, grid, screen flash and a gallery.

## Build and develop
- Build: `./build.sh` (no Xcode needed), then copy `build/Camera.app` to `/Applications`.
- Try it without a camera: `open -n build/Camera.app --args --demo` (saves to a temp folder).
- Tests: `build/Camera.app/Contents/MacOS/Camera --selftest <folder> [picture of a person]`.
- `@State` doesn't compile with the Command Line Tools alone, so view state lives in `CameraModel`.
- The app is signed ad hoc: after a rebuild macOS may ask for camera and microphone access again.

## Keys
Space shutter, 1/2/3 mode, F filters, G grid, T timer, M mirror, +/- zoom, Esc cancel timer.

## License
MIT, see [LICENSE](LICENSE).
