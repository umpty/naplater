<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag Naplater to Applications. To update, quit Naplater first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

Click the face in the menu bar. With its eyes open the Mac stays awake, with its eyes shut it may sleep. Click again to end it.

A click with the right button opens the menu:

- **Keep Awake For** takes 15 minutes to 8 hours, or no end. The time that is left is next to the face.
- **Keep Awake** says what: the Mac and its display, only the Mac while the display may turn off, or only the display. With only the display, the Mac may sleep as soon as somebody turns the display off.

A closed lid, Sleep in the Apple menu and an empty battery still put the Mac to sleep.

What Naplater shows is what macOS says, not what it hopes. `pmset -g assertions` shows the same. A time limit is given to macOS too, which ends it even when Naplater hangs, and when Naplater quits, nothing stays behind.

It asks for no permission and opens no network connection.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
