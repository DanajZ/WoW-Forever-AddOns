# ChatSweeper

## Unreleased

- Initial version: deletes chat lines of chosen message types (Combat types such as Item Loot, Experience and Reputation by default) from chat windows after a per-type delay, or once they have faded. Per-window on/off, pauses while a window is scrolled up, options panel, `/csweep` slash commands (`help`, `debug`, `test`, `now`, `on`, `off`).
- Each message type now has two delete triggers, and whichever comes first wins: **Faded** (delete once the line fades out) and **Secs** (delete N seconds after it arrives, even while the window is still showing lines; 0 = off). "When faded" now waits again if you hover or scroll the chat, so lines you're looking at aren't deleted. Existing settings carry over (old delay 0 = Faded, any other delay = Secs).
- `/csweep recent [n]` lists the last n chat lines (default 20, max 50) with their window, chat type, ChatSweeper category, what will happen to them (deleted after Ns / when faded, kept and why, or not tracked) and a short text preview. `/csweep debug` shows the last 8 the same way.
- Delay boxes no longer select their whole value when clicked; the cursor goes to the end instead.
- Fixed Secs values being lost when you closed Settings (or pressed Esc) without pressing Enter first. The value is now saved as you type, and Esc keeps it instead of reverting.
- Secs boxes show their whole value and take at most 4 digits (9999 s); larger saved values are capped. Saved values no longer look empty after a /reload (they were scrolled out of view, not lost); the boxes are now left-aligned.
