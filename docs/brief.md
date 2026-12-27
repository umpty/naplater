# Brief

| Field | Value |
|---|---|
| Size | application |
| Blueprint | [desktop-app.md](https://github.com/umpty/handbook/blob/main/blueprints/desktop-app.md) |
| Stack | swift |
| Owner | ssl |

## Problem

A Mac that is left alone goes to sleep, and takes the download, the build or the presentation with it. `caffeinate` prevents that from a terminal, and shows nothing. The programs in the menu bar do it with a click, but most of them show what they asked for and not what macOS made of it, and few of them tell what else keeps the Mac awake.

## Users

People who work on a Mac all day and sometimes leave it with something to finish: a build, a copy, a film, a talk.

## Prior art

| Tool | Used or read | Gets right | Gets wrong | We take |
|---|---|---|---|---|
| caffeinate, part of macOS | Used | Exact, ends with the program that it watches | Only in a terminal, no view of what is on | Waiting for a program to end |
| KeepingYouAwake 1.6.8 (MIT) | Read, its public pages and issues | One click, known by many | No schedule, no shortcut and no list, all asked for by its users | One symbol that says it all |
| Keepresso 1.31 (GPL) | Read, its public pages. No line of its code | Conditions of every kind, a command, a list of what keeps the Mac awake | A menu with 39 controls, next to fans, Wi-Fi and an administrator service | Nothing |
| Amphetamine 5 and 6 (GPL since 6) | Read, its public pages and issues. No line of its code | Rules for everything | Version 6 asks for macOS 27. A schedule that starts on the wrong day where the week begins on Monday | That report, as a test |
| DontSleep 1.0 (MIT) | Read, its public pages | Small, a command that a script can read | No conditions, no list | Nothing |

## What makes this one worth using

1. What it shows is read back from macOS each time. When macOS does not list what was asked for, it says so.
2. A time limit is part of the request, so macOS ends it even when the program hangs.
3. It asks for no permission, installs no service, opens no network connection, and does nothing while nothing changes.

## Stack

Swift, because it runs on macOS only and is built on IOKit and AppKit ([stack.md](https://github.com/umpty/handbook/blob/main/stack.md), step 1). No dependencies.

## Scope

In this order, each a slice that works by itself:

1. A menu with on and off, durations, the Mac or its display, the countdown.
2. Until a time, until a program quits, the list of what keeps the Mac awake, schedules, power, programs, a battery limit, a shortcut, opening at login.
3. A command for the terminal.

## Non goals

- A closed lid without a display. macOS allows it only with administrator rights.
- Statistics, and network of any kind.
- Colours for the symbol. It is black or white like its neighbours, and its shape says how things are.

## Updates

Not released yet. The application comes as a disk image with every release. An update is the next disk image. The application does not look for one. Preferences stay where they are, see [architecture.md](architecture.md#data).

## Budgets

In [architecture.md](architecture.md#constraints).

## Entry points

In [architecture.md](architecture.md#threats).

## Deviations

- **No Xcode project.** Swift Package Manager builds the program, and `make bundle` puts it into an application, as the desktop skeleton does for Rust. There is no store to satisfy, no real identity to sign with and no asset that needs Xcode, and one build system less can drift.
- **No App Sandbox.** The same program is the command for the terminal, and has to see when another program ends. It reads no files of others and has no network code.
- **Coverage of 80 percent** instead of 90. The symbol in the menu bar and the start of the application cannot run in `make check`. The live tests cover them.
- **Unsigned.** There is no Apple developer membership, so the disk image is signed ad hoc and the README says how to open it.

## Done

- The live tests pass on macOS 15, 26 and 27 with the packaged application.
- What the application says is the same as what `pmset -g assertions` says, in every state.
- No trigger ever ends what the user turned on, and nothing stays on after it was ended, shown by tests that fail on the opposite.
- A person used it for a week in place of another program.
