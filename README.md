<img src=".github/logo.svg" width="72" height="72" alt="">

# naplater

Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake.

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

When you close the lid, the display turns off, and with it macOS locks the Mac. After that:

| The closed Mac stays awake | The closed Mac goes to sleep |
|---|---|
| while it is locked, cool enough, and on a charger or above the battery limit | when it does not lock within ten seconds, after two tries |
| while somebody who unlocked it works on it, as over Screen Sharing, for up to 15 minutes | when it was unlocked, nobody used it for two minutes or it was unlocked for 15 minutes, and it does not lock again |
| while another display is connected with a cable. Then nothing is locked or turned off | on battery below the battery limit, and always below 10 percent |
| | when macOS reports that it is seriously hot |
| | when nobody would be asked for a password |
| | when the time is over, or naplater is turned off or ends |

Locked means that macOS asks for the password as soon as somebody opens the Mac. That is so when System Settings, Lock Screen asks for it immediately after the display turned off, the account has a password, and no Apple Watch nearby unlocks the Mac. Otherwise the closed Mac goes to sleep, and the menu says so before you close it. naplater looks every five seconds for as long as the lid is closed.

**It needs FileVault.** macOS does not tell whether an account has a password, and trying an empty one would leave a line about a failed login. With FileVault on, macOS takes no account without a password, unless an administrator removed the password rules of macOS. With FileVault off nobody can be sure, so the closed Mac goes to sleep.

Whoever unlocks a closed Mac, as over Screen Sharing, may work on it. When nobody typed or moved the pointer for two minutes, the display turns off and the Mac locks again. So for up to two minutes after that work, somebody who opens the Mac can use it. A program that moves the pointer by itself does not keep it open longer: 15 minutes after an unlock the display turns off and the Mac locks again, whatever is used.

A display that a program makes up does not count, and neither does one over the network or through a DisplayLink adapter. With such a one the closed Mac locks as if it were alone, and goes on once you unlocked it.

With another display on a charger the battery limit and the heat do not count, because macOS keeps the Mac awake there by itself. What happened is in the menu when you open the Mac again.

When naplater quits, is killed, moved to the bin or replaced, the lid counts again, and a closed Mac goes to sleep. A process of its own sees to that. It runs from a copy outside of the application, and macOS starts it again when somebody kills it. One case is left. When both are killed and the application and its folder in Application Support are removed, nobody lets go any more. Opening naplater again repairs that, and so does a restart. A guard that is frozen cannot let go, so naplater does it itself when it quits.

The kernel has one switch for the lid, shared by all programs. naplater makes the lid count again at every start and every Off, so another program or user that holds the lid loses it then. And when another program makes it count while naplater runs, naplater holds it again within about a minute.

On macOS 15 it was not proven that switching the display off locks the Mac: in a virtual Mac the session did not lock, with FileVault and without it, which is not caused by FileVault. naplater then lets the Mac go to sleep about ten seconds after the lid closed, and nothing stays held. A lock made by hand is recognised there.

This was tested with the real kernel and a made lid, not with a real MacBook. Not tested are real sleep with the lid closed, the heat, an hour closed on battery, and a charger or a display that comes or goes while the lid is closed. macOS may put the Mac to sleep then all the same. Nor were an Apple Watch, a display on a Mac with Intel, and a DisplayLink adapter.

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

`--lid` keeps it awake with the lid closed too, and fails when the Mac would sleep because of the password. With `--json` the answer is one object: `state` is `awake`, `off`, `low` when the battery is below the limit, or `unconfirmed`, next to `isRunning`, `scope`, `withLid`, `lid`, `until`, `secondsLeft`, `reason` and `others`. What does not apply is left out. `naplater --help` has the exit codes.

### Battery

On battery it ends below the limit, 10 percent unless you change it, and no trigger starts it. Turned on again by hand, it stays on.

### What it shows is what macOS says

After each change naplater reads the list of macOS, and only what is in it counts as awake. `pmset -g assertions` shows the same list. A time limit is given to macOS too, which ends it five seconds later by itself, also when naplater hangs. When naplater quits or is killed, nothing stays behind.

The list leaves out what does not stop sleep, such as what only concerns disks, and naplater itself.

It asks for no permission and opens no network connection. While With Lid Closed is on, it has a job in launchd and three files for it, and at no other time.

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
