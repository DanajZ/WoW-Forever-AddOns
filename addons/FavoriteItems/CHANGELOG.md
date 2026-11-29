# FavoriteItems

- Favorites can no longer be disenchanted: while Disenchant (or Prospecting/Milling, where they exist) is waiting for an item target, clicking a favorite in your bags shows a "can't be disenchanted" message instead of casting on it. `/fav debug` shows whether a destroy spell is pending.

- The key held while clicking a bag item to mark/unmark a favorite is now selectable: Alt (default, as before), Ctrl, Shift, Ctrl+Alt, Alt+Shift, Ctrl+Shift, Ctrl+Alt+Shift, or None (slash commands only). Set it in the options panel dropdown or with `/fav key ctrl+alt`. The keys held must match exactly, so Ctrl+Alt+click no longer also counts as Alt+click.

- Initial version: Alt+click an item in your bags to mark it as a favorite (gold star on the bag slot, line in the tooltip). Favorites can't be sold (right-click, drag, or Sell All Junk), put on the auction house, or deleted/dropped; they can still go in the bank. A favorite that somehow ends up in the buyback list gets a warning. Favorites are account-wide, by item ID. Off by default: enable with `/fav on` or the checkbox in Settings > AddOns > FavoriteItems. Slash commands: `/fav on | off | add | remove | list | help | debug`.
