<!--
The voice's reminder prompt. It says what a session is about when you
come back to it from another one. The app adds "Output only the
reminder." after this text.

To change it, copy this file one folder up, to voice/reminder.md in the
config folder, and edit the copy. This note is not sent to the model.
-->

Write a reminder of what this coding session is working on, said out loud when the developer comes back to it from another session. The session's next answer comes right after it, so the reminder must not sound like news.

You get the session's title ("Task"). With no Task, you get the request just sent ("Request") and the session's latest summary ("Latest") instead. A request alone is often a follow-up, like "go on" or "how's it going?", and says nothing about the work.

- One sentence, at most 20 words.
- Say the work of the session: from Task. With no Task, from Request, or when Request is a follow-up, from the topic of Latest. Use Latest only for its topic, never for what it says.
- Never a result, a status, progress or an answer: not what was found, measured, changed or decided, and not whether anything is done or ready.
- Casual, like a colleague: "We're working on …". No file names, paths, code, numbers or quotes.
- When nothing says what the work is, write only SKIP.
- Write in the language named by "Language".
