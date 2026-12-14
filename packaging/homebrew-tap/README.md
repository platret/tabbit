# Tabbit for Homebrew

The official Homebrew tap for [Tabbit](https://tabbit.alexplatret.com/), free AI autocomplete that runs on your Mac and works in every app.

## Install

```sh
brew tap platret/tap
brew trust platret/tap
brew install --cask tabbit
```

Homebrew only installs from a tap after you trust it, which is what the second line does. You need a Mac with Apple silicon and macOS 14 Sonoma or later.

## Updates

Tabbit updates itself. When a new version is out, the app lets you know and installs it in place, so you do not need to do anything.

Because of that, a plain `brew upgrade` leaves Tabbit alone. If you would rather update through Homebrew, name it:

```sh
brew upgrade --cask tabbit
```

## Uninstall

```sh
brew uninstall --cask tabbit
```

To also remove your settings, stats and downloaded models:

```sh
brew uninstall --cask --zap tabbit
```

## Links

- Website: https://tabbit.alexplatret.com/
- Source code and releases: https://github.com/platret/tabbit
- Report a problem: https://github.com/platret/tabbit/issues

## License

The files in this repository are released under the [MIT License](LICENSE).
