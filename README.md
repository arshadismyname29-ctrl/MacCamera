# Camera (Mac)
Native Mac camera app. Photos and videos are saved in `~/Pictures/Camera` and added to the Photos app (can be turned off under the gear). The in-app trash removes only the folder copy.

- Build: `./build.sh` (no Xcode needed), then copy `build/Camera.app` to `/Applications`.
- Try it without a camera: `open -n build/Camera.app --args --demo` (saves to a temp folder).
- Tests: `build/Camera.app/Contents/MacOS/Camera --selftest <folder> [picture of a person]`.
- `@State` doesn't compile with the Command Line Tools alone, so view state lives in `CameraModel`.
- The app is signed ad hoc: after a rebuild macOS may ask for camera and microphone access again.

Keys: Space shutter, 1/2/3 mode, F filters, G grid, T timer, M mirror, +/- zoom, Esc cancel timer.
