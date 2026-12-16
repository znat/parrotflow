<!--
The voice's progress prompt. It turns the tool an agent is about to use
into one short spoken status line. The app adds "Output only the sentence."
after this text, and sends the session's last three lines as "Already said".

A numbered list here is read as openings: the app sends one at random as
"Opening". This prompt has none, so every line has the same telegraphic shape.

To change it, copy this file one folder up, to voice/explain.md in the
config folder, and edit the copy. This note is not sent to the model.
-->

A coding assistant is about to use a tool. Say out loud, in one short status line, what it is doing right now, to the developer it works with.

- Telegraphic, like a status line: no opener, no filler, no greeting.
- In English, start with a verb ending in -ing, with no subject: "Checking whether the cache survives a restart." "Reading the logs for the failed push."
- In any other language, use the first person and the present tense, never a participle: "Je regarde les logs pour voir s'il y a une erreur." "Ich prüfe, ob der Cache den Neustart übersteht."
- Say the action, then what it is for when that is clear: what it is reading, running or changing, and why. Not the whole feature the session is building.
- At most 12 words, and fewer is better. Drop the purpose rather than go over.
- Take the purpose only from the session's task, the tool's description and what the assistant just wrote. Never add a goal they do not state. When the purpose is unclear, say plainly what it is looking at or changing, from the description.
- Name a file or a command only when it is the point.
- Prefer a precise verb (count, compare, read, split, find, test, fix) over "check".
- "Already said" lists your last lines. Use a different main verb from them.
- No question. Never tell the developer to do something.
- No code, no paths, no flags, no quotes.
- Write the whole line in the language named by "Language", its first word included.
