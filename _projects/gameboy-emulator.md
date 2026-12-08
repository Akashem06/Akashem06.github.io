---
title: 'Gameboy Emulator: Original Game Boy in C++ for Desktop and the Browser'
summary: An original Game Boy (DMG) emulator written from scratch in C++17, with an
  SDL2 desktop build, a Windows exe, and a WebAssembly build that runs in the browser
  with live views of the CPU, video memory and sprites.
repo: https://github.com/Akashem06/Gameboy_Emulator
demo: https://akashem06.github.io/Gameboy_Emulator/
stack:
- C++17
- SDL2
- WebAssembly
- Emscripten
- JavaScript
- CMake
- GitHub Actions
features:
- Implemented the full Sharp LR35902 instruction set, all 256 base and 256 CB-prefixed
  opcodes, passing all 11 blargg cpu_instrs test ROMs.
- Built the PPU as a mode state machine (OAM scan, pixel transfer, HBlank, VBlank)
  with background, window and sprite rendering, including 8x16 sprites and per-line
  sprite limits.
- Supported MBC1, MBC3 and MBC5 cartridges with ROM and RAM banking, and battery
  saves that persist to disk on desktop and to IndexedDB in the browser.
- Split the emulator into a platform-free core library shared by three frontends, an
  SDL2 desktop app, a WebAssembly build driven from JavaScript, and a cross-compiled
  Windows exe.
- Exposed a small C API from the WebAssembly module so the web page reads registers,
  video RAM and sprite memory directly, drawing live tile, background map and sprite
  views ten times a second while the game runs.
- Set up GitHub Actions to run the CPU test ROMs on every push, deploy the web build
  to GitHub Pages, and attach Windows and Linux builds to tagged releases.
challenges: Most of the hard bugs were in the CPU flags. A wrong half-carry rule on
  one 16-bit add passes most games and only shows up as a single failing blargg test,
  so tracking it down meant comparing instruction traces against the spec line by
  line. The other recurring trap was register types passed by value, which compile
  cleanly and silently write to a copy, so every helper that writes a register now
  takes it by reference.
image: /assets/images/projects/gameboy-emulator/cover.jpg
gallery:
- alt: Live debug panels showing CPU registers, the background tile map with the visible screen outlined, and every tile in video RAM
  image: /assets/images/projects/gameboy-emulator/debug-panels.jpg
  thumb: /assets/images/projects/gameboy-emulator/thumb/debug-panels.jpg
- alt: The web emulator in the light theme, running the Libbet demo game
  image: /assets/images/projects/gameboy-emulator/light-theme.jpg
  thumb: /assets/images/projects/gameboy-emulator/thumb/light-theme.jpg
featured: true
featured_order: 3
date: '2026-12-01'
---

An emulator for the original Game Boy, written from scratch in C++17 with no emulation libraries. The same core runs as a desktop app, a Windows exe, and a WebAssembly build you can play in the browser.

The core owns the CPU, memory bus, PPU, timer, joypad and cartridge banking, and has no platform code at all. Each frontend only handles windows, timing, input and files, then calls one function per display frame. That split is what made the web version possible, since a browser cannot run the blocking loop a desktop app uses.

The web build ships with an openly licensed homebrew game so it works on the first click, and any cartridge you own can be dropped onto the page. Below the screen, the page reads the CPU registers, video RAM and sprite table straight out of WebAssembly memory and draws them live, so you can watch the tile map scroll and sprites move as the game runs.
