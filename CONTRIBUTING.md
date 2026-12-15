# Contributing to Tabbit

Thanks for wanting to help. Bug reports, ideas, docs fixes and code are all welcome.

## Before you start

- **Bugs and ideas:** open an [issue](https://github.com/platret/tabbit/issues/new/choose). The forms ask for the few details that make a report useful.
- **An app misbehaves:** choose **Not working here?** from the Tabbit menu bar menu while you're in that app and include the report. See [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) for the manual check.
- **Bigger changes:** open an issue first so we can agree on the approach before you spend time on it.
- **Security issues:** do not open a public issue. See [SECURITY.md](SECURITY.md).

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Set up

You need a Mac with Apple silicon, macOS 14 or later, Xcode 26 or later and XcodeGen.

```bash
brew install xcodegen
git clone https://github.com/platret/tabbit.git
cd tabbit
make run
```

The Xcode project is generated from `project.yml` and is not checked in. Sources are picked up by folder, so a new Swift file needs no project edit. Run `make project` and open `Tabbit.xcodeproj` if you prefer working in Xcode.

When the app starts for the first time it asks for Accessibility and Input Monitoring. A debug build is a different app to macOS than a release build, so you may need to grant the permissions again after switching. If suggestions stop appearing after a rebuild, remove Tabbit from both lists in System Settings → Privacy & Security and add it again.

The website lives in `website/` (Vite and React):

```bash
cd website
npm install
../.github/scripts/design-components.sh   # once: placeholders for three licensed components
npm run dev
```

Three components in `website/components/design/` are licensed for the site but cannot be published, so they are not in the repo. The script above writes placeholders with the same exports: the page builds and runs, just without the footer paint, the animated download button and the heatmap.

## Code style

- Read [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) first. It explains the modules and the rules they follow.
- Swift and SwiftUI, following the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/). Match the style of the file you are editing.
- UI code is `@MainActor`. Model work runs off the main thread.
- The event tap callback must return within a few milliseconds. Decide synchronously, do the work async.
- Privacy rules are not negotiable:
  - Never read, store or suggest in secure fields.
  - Typed text never touches disk, except the words and phrases Tabbit learned or the user added (`Preferences.learnedWords` and `Preferences.learnedPhrases`) and the text shortcuts the user set up (`Preferences.textShortcuts`: the list is never put in the model prompt or learned from; expanded text in a field is field text like any other). Statistics are counts and app names only.
  - No network calls except model downloads and update checks, and the Ollama and LM Studio backends, which may only talk to this Mac. All of their requests go through `URLSessionLocalServerTransport`, which refuses any host but `localhost`, `127.0.0.1` and `[::1]` and never follows a redirect. Do not add another way to reach them, never offer or use a model the server runs elsewhere (Ollama cloud models, see `LocalServerAPI.isCloudModel`), and never log their prompts or answers. No analytics, ever.
- Keep changes focused. One pull request, one idea.
- Write user-facing text in plain, friendly English with short sentences.

## Tests

```bash
make test
```

Add or update tests in `TabbitTests/` for any change to the engine, inference, context, rewrite or stats logic. UI-only changes do not need tests, but please include a screenshot in the pull request.

## Pull requests

1. Fork the repo and create a branch from `main`, for example `fix/caret-position-in-notes`.
2. Make your change, with tests where they make sense.
3. Run `make test` and check that it passes.
4. Try the change in the running app (`make run`) in at least two apps.
5. Open a pull request and fill in the template. Link the issue it closes.

Small, well-described pull requests get reviewed fastest. If a review asks for changes, push new commits to the same branch.

## License

By contributing, you agree that your contributions are released under the [MIT License](LICENSE).
