<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag Naplater to Applications. To update, quit Naplater first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

Click the face in the menu bar. With its eyes open the Mac stays awake, with its eyes shut it may sleep. Click again to end it.

A click with the right button, or with ⌃ or ⌥ held, opens the menu:

- **Keep Awake For** takes 15 minutes to 8 hours, or no end. **Until** takes a time, **Until Quit** an application that is open. The time that is left is next to the face.
- **Keep Awake** says what: the Mac and its display, only the Mac while the display may turn off, or only the display. With only the display, the Mac may sleep as soon as somebody turns the display off.
- **Also Keeping Awake** lists everything else that keeps the Mac awake at this moment, why, and since when. A click on an application brings it to the front.

A closed lid, Sleep in the Apple menu and an empty battery still put the Mac to sleep.

### Triggers

Under Settings, Triggers, the Mac stays awake by itself:

- in the hours of a schedule, on the days that you choose. One that ends before it starts goes on into the next day, and belongs to the day where it starts;
- on the power adapter, or on battery;
- while an application runs.

What you did last wins. A trigger never ends what you turned on. When you turn it off, or choose an end, while a trigger is on, that trigger is quiet until the next time that it starts.

### Battery

On battery it ends below the limit, 10 percent unless you change it, and no trigger starts it. Turned on again by hand, it stays on.

### What it shows is what macOS says

After each change Naplater reads the list of macOS, and only what is in it counts as awake. `pmset -g assertions` shows the same list. A time limit is given to macOS too, which ends it five seconds later by itself, also when Naplater hangs. When Naplater quits or is killed, nothing stays behind.

The list leaves out what does not stop sleep, such as what only concerns disks, and Naplater itself.

It asks for no permission, installs no service and opens no network connection.

## Configuration

Everything is in Settings: opening at login, a shortcut that works in every program, how long a click lasts, the countdown, the battery limit and the triggers.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
