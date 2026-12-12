## 1.1.0

- **New: tracker.** Your tracked plans' next steps on screen, styled like the quest tracker: how many of each item you have and still need, the mob to farm, the distance to the current step, and items the route can't cover. Click a step for a waypoint, right-click for more. Off by default: turn it on in `/survey options` > Tracker, or type `/survey tracker`. It sits below the quest tracker (and below Quest Cartography's route tracker), or drag it anywhere once detached.
- **New:** change how many you're farming for right in the map tab (the Crafts / Amount box under the progress bar), and delete a plan with the new Delete Plan button there (click twice to confirm).
- **Fix:** routes could send you to a vendor that doesn't sell the item on Forever. Resource Survey now remembers what each vendor you open sells and corrects the route straight away.
- **Fix:** confirmations no longer use Blizzard's popup dialogs, which could cause "ResourceSurvey has been blocked from an action". Forgetting recorded loot is now `/survey forget yes`.
- **Data:** Forever drop rates from Everloot refreshed.
