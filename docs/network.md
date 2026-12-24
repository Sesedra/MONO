# Network

MONO works offline. The features that need a connection are off until the user turns each one on, and can be turned off in one gesture.

The rules: consent per feature; no telemetry; the least that works is sent; free, documented services used within their terms; few requests; no alert when there is no connection.

## How it works

```
module -- ConnectedRequest --> ConnectedServing (MonoCore, a protocol)
                                    |
                             NetworkService (MonoNetwork)
                agreed? -> declared? -> cached? -> within limits? -> ask
                                    |
                         URLSessionTransport: the only file of MONO that connects
```

- **A module cannot open a connection.** It asks through `ConnectedServing`. Without a service the answer is `notAllowed`, so every feature lives without it.
- **What may be sent is declared** in `ConnectedCatalog`: servers, paths, the name of each parameter, rounding for positions. Anything else makes the whole question refused. There is no way to send a body.
- **Consent carries the version of what was disclosed.** If what is sent or who receives it changes, the user is asked again. Withdrawing stops what runs and erases what was kept.
- **No timer, no retry, no refresh in the background.** A widget asks when it is shown.

| Rule | Value |
| --- | --- |
| Encryption | HTTPS only, TLS 1.2 or later; redirections only to the same server |
| Kept by the session | Nothing: no cookie, credential, cache or language |
| Freshness | What the server says, never less than the feature's minimum, never more than 7 days |
| Limits | Per feature and hour; a server that asks for silence gets it |
| Cache | 64 answers per feature in memory, 4 MB on disk; file names are hashes |
| Low Data Mode | Nothing is asked, and MONO says why |
| Journal | The last 50 exchanges, in memory: when, which feature, which server, how many bytes. Never what was asked |

`SourceRulesQATests` holds the rule: networking types are allowed in one file. Sparkle is the one exception: see [secure-updates.md](secure-updates.md).

## Weather

[Open-Meteo](https://open-meteo.com/en/terms): free for non-commercial use, no key, data under CC BY 4.0. MONO has no advertising and no subscription; a fork that has them needs its own agreement with the service.

- The user types a town. MONO does not ask for the location permission.
- Sent: that text and MONO's language; then the position of the town, rounded to two decimals, about a kilometre.
- When the Island opens with the weather on it, and every half hour if it stays open. At most 20 questions an hour.
- Offline: the last answer for three hours, with its hour; then "No connection".

## Updates

The site of MONO learns that a copy of a given version asked for the list of versions; GitHub, that somebody downloaded a file. How an update is verified: [secure-updates.md](secure-updates.md).

MONO also reads the state of the connection (`ConnectionState.swift`, Apple's Network framework) to respect Low Data Mode. That opens nothing.

## Links

A link opens in the user's browser; MONO itself connects to nothing. "Report a Problem" (`ProblemReport.swift`) is the only one that carries values: the version and build of MONO, the version of macOS and the kind of processor, in the address of a form on GitHub.
