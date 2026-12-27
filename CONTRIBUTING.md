# Contributing

This project follows the [umpty handbook](https://github.com/umpty/handbook). Read `process.md` there before the first change.

```sh
make check
```

runs the lint, tests and audit of CI. `make fmt` formats. A change is ready when `make check` passes.

`make bundle` puts the application and a disk image into `dist`.

## Requirements

- macOS with Xcode, for the version of Swift in `.swift-version` or newer
- make, curl, git, jq and openssl
- `make setup` installs the remaining tools

## Views

The tests draw every window without showing it. To look at them:

```sh
mkdir -p /tmp/views && NAPLATER_PICTURES=/tmp/views swift test
```

## Tests

`make check` keeps the Mac awake for a few seconds, to compare with `pmset`. It shows nothing on the screen and changes no setting.

The tests of the guard for the closed lid start real jobs of launchd and call the kernel. `Tests/recorder` stands between the guard and the kernel, writes down what is sent, and gives the Mac a lid that files close. They change how the Mac sleeps, so they are skipped anywhere but on a worker of GitHub. A worker has no lid, so what the kernel makes of it is tried by hand on a MacBook.

```sh
NAPLATER_SOAK=1800 swift test --filter SoakTests
```

runs the menu, the settings and the real list of macOS for half an hour without showing them, and fails when the memory grows.

`live/run.sh` installs the disk image and uses it with a real mouse. It takes over the screen and changes the clock, so it only runs on a worker of GitHub, in `live.yml`. Its pictures are an artifact of the run.

## Deviations

- Coverage is 80 percent. The symbol in the menu bar, the real hot keys and the start of the application are a thin shell that `make check` cannot run. The live tests cover it.
- There is no Xcode project and no App Sandbox. The reasons are in [docs/brief.md](docs/brief.md#deviations).
- `.github/platforms` has macOS only, because everything here builds on its frameworks.
- `release.yml` belongs to this project, because the one for Swift does not run `make bundle` and a release would have no disk image.
