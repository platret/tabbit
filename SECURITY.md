# Security policy

Tabbit sees what you type, so security and privacy issues matter a lot here. Thank you for helping keep it safe.

## Reporting a vulnerability

Please **do not** open a public issue for security problems.

Report them privately through GitHub Security Advisories:
[Report a vulnerability](https://github.com/platret/tabbit/security/advisories/new)

Please include:

- what the issue is and what an attacker could do with it,
- steps to reproduce, or a proof of concept,
- the Tabbit version (or commit) and your macOS version.

You will get a reply within a few days. Once the issue is confirmed, a fix is prepared and released, and you are credited in the advisory unless you prefer not to be.

## What counts

Examples of issues we want to hear about:

- typed text being written to disk (other than the words and phrases Tabbit has learned or you added, and the text shortcuts you set up, which you can see and delete in Settings), logged, or sent over the network,
- your list of text shortcuts reaching the model prompt, or an expansion being learned from,
- field text, window titles, web addresses or document names showing up in the "Not working here?" report or the month card picture,
- text read from password or one-time-code fields,
- screen context being kept after use,
- model downloads or update checks that could be tampered with,
- a request from the Ollama or LM Studio backends to any host that is not this Mac (anything but `localhost`, `127.0.0.1` or `[::1]`), including through a redirect, a proxy, or an address that only looks local (such as `localhost.example.com` or `127.0.0.1.nip.io`),
- an Ollama cloud model (one Ollama lists with a remote host, or named `…:cloud`) being offered, picked or sent text, since Ollama would forward that text off this Mac,
- typed text or prompts showing up in logs or error messages from those backends,
- anything that lets another app or website read what Tabbit sees.

## What Tabbit keeps and shares

- **Kept on this Mac:** the words and phrases Tabbit learned or you added, the text shortcuts you set up, and your settings, such as the writing style you pick for an app (the app's name and ID, and the style). Statistics are counts and app names.
- **Not saved:** the language you write in. Tabbit works it out on your Mac with Apple's language tools and only remembers it in memory while you stay in that field. The same goes for the suggestions you turn down there, so they do not come back: they are gone once you type in another field, switch apps, pause Tabbit or quit it.
- **The month card** and its share picture use counts only (words, suggestions, days). They never include app names or anything you typed. The picture is made on your Mac and only goes where you send it.
- **Ollama and LM Studio:** if you pick one as the provider, Tabbit sends your text to that app on this Mac and nowhere else. Tabbit only accepts a loopback address, checks every request again before it is sent, refuses redirects and skips proxies. It hides and refuses Ollama's cloud models, which Ollama would run in its cloud. Tabbit can't see LM Studio's LM Link: if you link devices there, a model on another device looks local, so pick one loaded on this Mac. The check-up report says which provider you use, whether a model is picked and whether its server answered, never the address, the model's name, the prompt or the model's answer.
- **The "Not working here?" report** (menu bar menu, or Settings → Support) holds only versions, the app's name, bundle ID and version, yes/no checks about the focused field and its character count. It never holds text from your fields, window titles, web addresses or document names. Tabbit sends nothing: you can copy it, or open a prefilled GitHub issue in your browser and edit it before you submit.

## Supported versions

Tabbit has not had its first release yet. Until it does, fixes land on `main`. After that, security fixes go into the latest release.
