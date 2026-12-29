# Architecture

## Context

naplater is a menu bar application. It talks to the power management of macOS through IOKit, which keeps a list of everything that prevents sleep, to the clocks and the battery of the Mac, and to the list of applications that run. It opens no network connection. The live tests look for one.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `NaplaterCore` | Values and rules: `Schedule`, `Triggers`, `Rules`, which decides between them, the user and the battery, `Holder`, which puts the list of macOS into words, and preferences. `Keeper` asks for assertions and reads back what became of them. No windows and nothing of macOS | Foundation |
| `NaplaterInterface` | The menu, the settings, the face, the shortcut, and `Application`, which connects the parts. Reaches the system only through the protocols in `Platform.swift` and the core | `NaplaterCore`, AppKit, SwiftUI |
| `NaplaterSystem` | The real assertions, clocks, battery, programs, hot keys and login item, the lid and its guard, and `ControlSocket`, where the command and the guard meet the application | `NaplaterCore`, `NaplaterInterface`, IOKit, Carbon |
| `NaplaterApp` | The symbol in the menu bar, the command, and the start | All |

The core reaches the system only through protocols, so every rule is tested with a list and a clock made for it.

## Concurrency

The main actor owns all state. Waiting is a task that sleeps until a moment, and only one is planned at a time. Only the guard of a closed Mac looks every five seconds. Nothing else polls: the program runs when a planned moment comes, when somebody uses it, or when macOS tells that the clock, the time zone, the battery or the list of applications changed, that a process ended, or that the Mac woke up. macOS does not tell when somebody else starts or ends to keep it awake, so the list is read again each second while the menu is open, and only then. One thread waits for commands. It has no state, and every answer comes from the main actor.

## Data

| What | Where | Format |
|---|---|---|
| Preferences | The defaults of `io.github.umpty.naplater` | One key for each preference. One that cannot be read falls back alone |
| The job of the guard | `io.github.umpty.naplater.lid.plist` in `~/Library/Application Support/Naplater`, only while the lid is held, as are the next two | A job of launchd |
| Its plan | `io.github.umpty.naplater.lid.json` beside it. Gone as soon as the guard ends | JSON |
| Its program | `naplater-lid` beside it | A copy of the program of the application, compared with it at each start |
| Commands | `~/Library/Application Support/Naplater/control`, a socket for its owner only | One request with a version, and one answer, both as JSON |

Whether the Mac is kept awake is never stored. After a restart it is off.

## Flows

**Turning it on.** The length becomes an end: a moment on the clock that nobody can change for a length, a moment on the wall for a time. `Keeper` asks macOS for one assertion for each kind of sleep, with the seconds that are left as its limit. Then it reads the list of macOS. Only when all of them are in it, the face opens its eyes. When one is missing, the menu says that macOS does not confirm it.

**A change while it is on.** The new assertions are asked for first and the old ones are let go of after, so that there is no moment without.

**The end.** The planned moment comes, the assertions are let go of, and the list is read again. macOS ends them at the same moment by itself, also when the program hangs. When the program is killed, macOS removes them at once.

**Who decides.** `Rules` gets the facts and keeps what the user did last. The user comes before every trigger, and the battery limit before both, unless the user turned it on when the battery was low already. Turning it off, or choosing an end, makes the triggers that are on at that moment quiet until each of them was off by itself. A trigger that starts later still counts.

**The closed lid.** `SystemLidJob` asks launchd away from the main thread, one request after the other, and only the last wish counts: waiting on the main thread would let the run loop start a second request inside the first. It gives launchd a job, `naplater lid-guard`, with a plan in a file: the process and the place of the application, the battery limit and the deadline. launchd runs it from a copy in a folder that only the user can open, because it could not start a guard again whose program is gone. When the plan changes, the same process reads it again and holds the lid all the while, because a closed Mac would sleep in the moment between two guards. One that launchd starts again reads the last plan. That process, `LidGuard`, tells the kernel that the lid does not count, tells the application that it holds, and is the only one that does. It looks again when the lid, the battery, the heat, the displays or the lock change, and every five seconds while the Mac is closed and alone. What it saw before never counts: a Mac that is not locked any more is left to whoever works on it, and after two minutes without use, or 15 minutes after the unlock whatever is used, the display turns off again. The display is turned off a second time when the Mac did not lock within five seconds, and one that does not lock within five more sleeps. It is locked by macOS, because the guard turns the display off. Its rules, `LidRules`, are values and tested without a Mac. They tell a Mac that is closed and alone, which has to lock, from one that is closed at another display, which must not. When the guard does not say within four seconds that it holds, it is started anew, and when that takes eight more, the menu says that it could not start, and the reason is in the log. When it ends for any reason, it makes the lid count again first. Only when the kernel took that it ends with 0, and after anything else launchd starts it again. The kernel then puts a closed Mac to sleep, and five seconds later the guard asks for sleep itself, because something else could prevent it. That is also so when launchd ends it, and the application never stops a guard that ends by itself. The first thing that it does at its end is to remove its plan, so that one that launchd starts after it was killed holds nothing. The last is to remove its files and its job. A guard that holds while nobody wants it is stopped, turning naplater off always ends the job and waits until launchd forgot it, and the application lets go of the lid itself after that and at each start. It cannot look first, because the kernel tells nobody whether the lid is held. The kernel has one switch for the lid, for all programs, and does not tell who turns it. So the guard holds it again each minute and whenever something changes.

| What ends | What makes the lid count again |
|---|---|
| naplater is turned off or quits | launchd ends the guard, which lets go first |
| naplater is killed | The guard sees the end of its process |
| naplater hangs | The deadline, the battery limit and the heat, which the guard knows by itself |
| naplater is moved, removed or replaced | The guard watches its place on the disk |
| The guard is killed | launchd starts it again from its copy. It holds when naplater still runs, and lets go when not |
| Both are killed, and the application is removed | The same |
| Both are killed, and all files are removed | The next start of naplater, or a restart |
| The guard is frozen and naplater quits | naplater lets go of the lid itself when it quits, if it was wished |
| The user logs out | launchd ends the guard |
| The Mac is restarted | The kernel starts without it, and the job is known to launchd only until then |

**What protects a lock.** macOS has no question for whether an account has a password: `LAContext` says yes for an empty one too. Trying the empty one does not count as a failed login and cannot lock the account, but it leaves a line about a failed one in the log, so nobody tries. What is certain without a try is FileVault: while it is on, macOS refuses an empty password for every account that unlocks the disk, and it cannot be turned on with one, unless an administrator removed the password rules of macOS. Tried on macOS 15 and 27. The questions about a watch, the account and `fdesetup` get two, two and three seconds. The last certain answer stands when one does not come, and only the third one in a row makes the Mac count as not protected. The lock setting gets four seconds, and a report never promises the lid while it is being read: the command asks once, and looks again until it is read. So a Mac is protected when FileVault is on and the account has a secure token, and in every other case it sleeps. `LAContext` tells whether a watch nearby could unlock the Mac, and then it sleeps too.

**What counts as a display.** The list of macOS also has displays that a program makes up, with any maker. Only one that a driver found at the end of a cable, with the same maker and model, is real.

**A schedule.** Its hours are put on the days of the calendar from yesterday to next week, so that summer time and time zones are those of the calendar. What touches is one span. The next start or end is the next planned moment.

**The list.** Entries that keep neither the Mac nor its display awake are left out. An entry that is held for another program, such as sound, counts for that program, and a helper for the application that it lies in. Parts of macOS get the names people know. The display that is on because somebody uses the Mac is one line at the end.

**A command.** The program finds words on its command line, reads them, and sends one request to the socket. When nobody answers, it opens the application and tries again for 15 seconds. The application does what the menu would do and answers with what macOS lists. The command then reads the list itself, and only when both say the same it exits with 0. Without the application, `status` still lists what keeps the Mac awake.

**After the start.** `hdiutil` says which images are mounted. When the application runs from one of its own, it offers to move itself to Applications, and the version that was there goes to the bin. When it runs from anywhere else, it ejects its own images, without force. It knows them by the name of their volume and reads nothing on them, which could need a permission.

**The clock is changed, or the Mac wakes up.** The end is compared again with both clocks, and macOS gets a new limit when that differs by more than a second.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| The battery | The end of a session | The program may hang or be killed | The Mac stays awake for ever | The limit is part of the assertion, and an assertion ends with its program |
| The trust in what is shown | The list of macOS | Every program can add to it | Entries that cannot be read, or none at all | Each entry is read on its own. No answer counts as not confirmed |
| The person who reads the list | The names in it | Every program chooses its own | Line breaks, invisible or reversing characters, endless names | They are taken out, and a name is cut at 48 characters |
| The Mac in a bag | The closed lid | Whoever opens the Mac, heat, an empty battery | The Mac stays awake although nobody expects it, or is open to anybody | The rules of the guard, and the table above |
| The battery, the application | The socket | Other users of the machine, programs of the same user | Commands of somebody else, requests that make it fail or wait | The folder and the socket are for the owner only, and the user of the other side is asked. A request has 16 KB and two seconds, and every number in it a range |
| The person at the terminal | The words of a command | A script may pass on what it got | Escape codes in an error | They are taken out of everything that is repeated |
| The application | Preferences on disk | Another program of the same user | Values that make it fail | Each value is checked on its own and falls back |

Out of scope: a program that already runs as the same user, which can keep the Mac awake or put it to sleep by itself. That holds for the lid too: the kernel takes the request from every program.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel. The live tests run on Apple silicon.

| Budget | Target | Measured by |
|---|---|---|
| From choosing in the menu to awake in the list of macOS, most of it the menu that closes | under 500 ms | `live/main.swift` |
| Processor when idle for 60 s | under 0.05 s | `live/run.sh` |
| Memory | under 40 MB | `live/run.sh` |
| Disk image | under 3 MB | `make bundle` |

## Design tokens

The menu is one of the system, so its sizes and colours are too. `Sources/NaplaterInterface/Theme.swift` has those of the settings, and `Face.swift` those of the face.
