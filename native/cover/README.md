# Optional Windows JPEG worker

When CMake finds Cargo on Windows x64, it builds the locked Rust crate in release mode and places `navivibe_cover.dll` beside the app. The existing Dart artwork isolate calls it for square thumbnails. Image widgets, player controls and metadata parsing are unchanged.

Only 4:4:4 and 4:2:0 YCbCr JPEGs without EXIF data are eligible. The worker limits input to 16 MiB and 4096 pixels per side, and output to 512 pixels per side. Unsupported images, rejected headers and a missing DLL or entry point use the Dart path. Other platforms keep the Dart implementation.

The caller owns both buffers. The decoder copies no pointers out of the call. It returns the RGBA byte count on success and zero on rejection. The test allows small integer rounding differences and requires identical alpha.

## Reproduce the checks

From the repository root in PowerShell, run the following on Windows x64 with Rust, Visual Studio and Flutter installed. Run the first probe before copying the DLL into a fresh temporary directory.

```powershell
cargo test --manifest-path native/cover/Cargo.toml --release --locked
cargo clippy --manifest-path native/cover/Cargo.toml --release --locked -- -D warnings
flutter build windows --release --no-pub
$probe = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid()))
$exe = Join-Path $probe.FullName 'check_cover.exe'
dart compile exe tool/bench/cover_decoder.dart -o $exe
& $exe --missing
Copy-Item -LiteralPath build/windows/x64/runner/Release/navivibe_cover.dll -Destination $probe.FullName
& $exe
```

The probe generates its own images. It checks unsupported inputs, narrow and wide dimensions, noisy patterns and smooth gradients. Timed runs alternate the Dart and native paths after warmup. They include allocation, FFI and output copying. They exclude network, disk, Flutter rendering and isolate startup.
