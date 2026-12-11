## 1.2.2

- **Fix:** quests whose objective is a scripted event, an escort or an area to explore (Mother's Milk, Missing In Action, The Fargodeep Mine, ...) went straight from pickup to turn-in. That objective now gets its own route step, named the way the quest log names it, and it's ticked off from the quest log. In a dungeon quest it joins that dungeon's run ("Run Blackrock Spire: Milked"); elsewhere it's a step at the quest giver.
