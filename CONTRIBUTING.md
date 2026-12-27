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

## Tests

`make check` keeps the Mac awake for a few seconds, to compare with `pmset`. It shows nothing on the screen and changes no setting.

`live/run.sh` installs the disk image and uses it with a real mouse. It takes over the screen, so it only runs on a worker of GitHub, in `live.yml`. Its pictures are an artifact of the run.

## Deviations

- Coverage is 80 percent. The symbol in the menu bar and the start of the application are a thin shell that `make check` cannot run. The live tests cover it.
- There is no Xcode project and no App Sandbox. The reasons are in [docs/brief.md](docs/brief.md#deviations).
- `.github/platforms` has macOS only, because everything here builds on its frameworks.
