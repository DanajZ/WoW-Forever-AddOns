# FavoriteItems

- Bank: favorites now show the star in the bank too, and can be marked/unmarked there with the toggle click.
- Toggle click: pick the mouse button (left, right, middle, mouse button 4/5, or off) and the modifier keys separately, in the options panel or with `/fav key`, e.g. `/fav key middle`, `/fav key alt+shift+left`, `/fav key ctrl+button4`. Middle-click and buttons 4/5 can be used without a modifier; plain left/right click can't. Existing settings carry over (old "None" becomes "Off").
- New key binding "Mark / unmark the item under the mouse" (Options > Keybindings > AddOns > FavoriteItems): bind any keyboard key or combination. Works on bag and bank slots, Auctionator's bag list, and anything else that shows an item tooltip. No default key.
- New option "The mark click only marks" (off by default; checkbox in the options panel or `/fav only on`): while exactly the toggle keys are held over an item slot in your bags or bank, the click only marks the favorite instead of also doing Blizzard's action (e.g. Shift+click won't also open Split Stack). Clicks anywhere else are unaffected. `/fav debug` shows the click settings, binding and whether the block is active.

- Auctionator support: favorites get the star in Auctionator's Selling tab bag list, selecting one there prints a warning, and its Post button (and Enter / the post keybinding) won't post a favorite. Before, Auctionator's own bag list bypassed the protection. Covered by the existing `/fav on` switch; `/fav debug` shows the Auctionator hook state.

- Favorites can no longer be disenchanted: while Disenchant (or Prospecting/Milling, where they exist) is waiting for an item target, clicking a favorite in your bags shows a "can't be disenchanted" message instead of casting on it. `/fav debug` shows whether a destroy spell is pending.

- The key held while clicking a bag item to mark/unmark a favorite is now selectable: Alt (default, as before), Ctrl, Shift, Ctrl+Alt, Alt+Shift, Ctrl+Shift, Ctrl+Alt+Shift, or None (slash commands only). Set it in the options panel dropdown or with `/fav key ctrl+alt`. The keys held must match exactly, so Ctrl+Alt+click no longer also counts as Alt+click.

- Initial version: Alt+click an item in your bags to mark it as a favorite (gold star on the bag slot, line in the tooltip). Favorites can't be sold (right-click, drag, or Sell All Junk), put on the auction house, or deleted/dropped; they can still go in the bank. A favorite that somehow ends up in the buyback list gets a warning. Favorites are account-wide, by item ID. Off by default: enable with `/fav on` or the checkbox in Settings > AddOns > FavoriteItems. Slash commands: `/fav on | off | add | remove | list | help | debug`.
