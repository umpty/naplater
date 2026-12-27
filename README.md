<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag naplater to Applications. To update, quit naplater first and do the same. Opened from the disk image, naplater offers to move itself, and once it is installed it ejects the image.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

The face in the menu bar has its eyes open while the Mac is kept awake, and shut while it may sleep. A click opens the menu:

- **Turn On** and **Turn Off** come first, with how things are below.
- **Keep Awake For** takes 15 minutes to 8 hours, or no end. **Until** takes a time, **Until Quit** an application that is open. The time that is left is next to the face.
- **Keep Awake** says what: the Mac and its display, only the Mac while the display may turn off, or only the display. With only the display, the Mac may sleep as soon as somebody turns the display off.
- **Also Keeping Awake** lists what else keeps the Mac awake at this moment, why, and since when, also when sleep is switched off with `pmset`. A click on an application brings it to the front.

Sleep in the Apple menu and an empty battery still put the Mac to sleep, and so does a closed lid, unless you choose otherwise:

### With the lid closed

**With Lid Closed**, below Keep Awake, keeps a MacBook awake when you close it, also without a display and without a charger. It is off by default, turns naplater on when it is off, and is over when naplater turns off. It needs no password.

When you close the lid:

- the display turns off, and with it the Mac locks. For that, System Settings, Lock Screen has to ask for the password immediately. When the Mac is not locked after five seconds, it goes to sleep, so nobody can open it and go on;
- on battery it goes to sleep below the battery limit, and always below 10 percent;
- it goes to sleep when macOS reports that it is seriously hot.

What happened is in the menu when you open it again. At another display nothing is locked or turned off, also when the lid was closed before. On a charger the limits do not count there either, as macOS does it.

It never outlasts naplater: when naplater quits, is killed, moved to the bin or replaced, the lid counts again, and a closed Mac goes to sleep. A process of its own sees to that, and macOS starts it again when somebody kills it. A restart clears everything.

Tested with the real kernel and a made lid, but not yet for hours on a real MacBook: when a charger or a display is connected or taken away while the lid is closed, or another program changes the same switch of macOS, the Mac may sleep all the same.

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
sudo ln -sf /Applications/naplater.app/Contents/MacOS/naplater /usr/local/bin/naplater
```

```sh
naplater 2h
naplater until 18:00
make & naplater while $!
naplater 2h --lid
naplater on
naplater off
naplater status
```

A command does the same as the menu, and opens naplater when it does not run. `naplater on` is Turn On, and lasts as long. It says how things are after it, and exits with 0 only when macOS confirms it. `naplater status` also lists what else keeps the Mac awake:

```
Awake: until 18:00, 1h 42m left

Also keeping awake:
Music  Sound, since 17:04
```

`--lid` keeps it awake with the lid closed too, and fails when the Mac would sleep because the password is not asked immediately. With `--json` the answer is one object: `state` is `awake`, `off`, `low` when the battery is below the limit, or `unconfirmed`, next to `isRunning`, `scope`, `withLid`, `lid`, `until`, `secondsLeft`, `reason` and `others`. What does not apply is left out. `naplater --help` has the exit codes.

### Battery

On battery it ends below the limit, 10 percent unless you change it, and no trigger starts it. Turned on again by hand, it stays on.

### What it shows is what macOS says

After each change naplater reads the list of macOS, and only what is in it counts as awake. `pmset -g assertions` shows the same list. A time limit is given to macOS too, which ends it five seconds later by itself, also when naplater hangs. When naplater quits or is killed, nothing stays behind.

The list leaves out what does not stop sleep, such as what only concerns disks, and naplater itself.

It asks for no permission and opens no network connection. While With Lid Closed is on, it has a job in launchd, and at no other time.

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
