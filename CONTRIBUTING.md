# Contributing

Start with the [architecture](docs/Architecture.md) and [test guide](docs/Testing.md). Use Swift 6 on macOS. The test suite uses synthetic windows and local HTTP fixtures.

1. Run `swift test`. Build with `Scripts/build.sh` and open the app bundle.
2. Add a test at the narrowest public interface that can demonstrate the change. Test cancellation or refusal for any new action.
3. Format edited Swift files with `xcrun swift-format format -i <paths>` from the root.
4. In the pull request, describe what changed, how to reproduce it and what you verified. For UI changes include a synthetic screenshot in both appearances.

Use synthetic content in tests and bug reports. Follow [SECURITY.md](SECURITY.md) for sensitive reports.
