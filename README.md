<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

Not released yet.

## Install and update

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- naplater
```

Run the same command again to update. With Homebrew: `brew install umpty/tap/naplater` and `brew upgrade`.

## Usage

```sh
naplater
naplater umpty
```

```swift
import Naplater

print(greet("umpty"))
```

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
