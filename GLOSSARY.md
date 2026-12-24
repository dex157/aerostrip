# AeroStrip

A strip of workspace cards drawn on top of the AeroSpace window manager.

## Language

**Snapshot card**:
A card that shows its windows as they look, with the icons of its apps in the corner.
_Avoid_: Thumbnail card, preview card

**Blank card**:
A card that shows its windows in gray, with the icons of its apps in the corner, like a **Snapshot card** without the snapshots.
_Avoid_: Placeholder card, empty card

**Icon card**:
A card that shows its windows as outlines in the colors of their apps, with an icon in the middle of each window or stack of windows.
_Avoid_: Framed icon card, outline card

**Shift**:
The movement of the cards to their new places when their order changes.
_Avoid_: Transition, reorder animation

**Decorations**:
The app icons, unread badges and stage letter placed on a card.
_Avoid_: Overlays, labels

**Motion**:
Everything that moves between what is displayed and the next strip: the **Shift** and the movement of the **Decorations**, which can outlast it.
_Avoid_: Animation

**Carry**:
Dragging a window with the mouse, by itself or from its card. Let go over a card, the window moves to the workspace of that
card; from a card it can also go to the current workspace.
_Avoid_: Drop (cards drop into the strip), drag

**New card**:
The dashed outline beside the cards while a window is carried there. It stands for a workspace without a card.
_Avoid_: Empty slot, placeholder

**Slide**:
The movement of a stage letter down its card to make way for the icons of other cards.
_Avoid_: Letter offset, letter drop
