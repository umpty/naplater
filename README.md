<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag Naplater to Applications. To update, quit Naplater first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

The face in the menu bar has its eyes open while the Mac is kept awake, and shut while it may sleep. A click opens the menu:

- **Turn On** and **Turn Off** come first, with how things are below.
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

### In a terminal

The application is its own command. This gives it a short name:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf /Applications/Naplater.app/Contents/MacOS/naplater /usr/local/bin/naplater
```

```sh
naplater 2h
naplater until 18:00
make & naplater while $!
naplater on
naplater off
naplater status
```

A command does the same as the menu, and opens Naplater when it does not run. It says how things are after it, and exits with 0 only when macOS confirms it. `naplater status` also lists what else keeps the Mac awake:

```
Awake: until 18:00, 1h 42m left

Also keeping awake:
Music  Sound, since 17:04
```

With `--json` the answer is one object: `state` is `awake`, `off`, `low` when the battery is below the limit, or `unconfirmed`, next to `isRunning`, `scope`, `until`, `secondsLeft`, `reason` and `others`. What does not apply is left out. `naplater --help` has the exit codes.

### Battery

On battery it ends below the limit, 10 percent unless you change it, and no trigger starts it. Turned on again by hand, it stays on.

### What it shows is what macOS says

After each change Naplater reads the list of macOS, and only what is in it counts as awake. `pmset -g assertions` shows the same list. A time limit is given to macOS too, which ends it five seconds later by itself, also when Naplater hangs. When Naplater quits or is killed, nothing stays behind.

The list leaves out what does not stop sleep, such as what only concerns disks, and Naplater itself.

It asks for no permission, installs no service and opens no network connection.

## Configuration

Everything is in Settings: opening at login, a shortcut that turns it on and off in every program, how long Turn On lasts, the countdown, the battery limit and the triggers.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
