# One-way magnetic playlist windows

BASSmac 0.6.10 makes the main player the only leader of an attached playlist. Move the player to carry the attached playlist; drag the playlist itself independently and release it near an edge to attach again. Pull it away to detach, without a modifier key.

- Snap on playlist drag release within the existing 14-point threshold. Option-drag bypasses snapping.
- An independent playlist never follows or gets picked up by a passing main window.
- Existing saved window positions and attachment data remain compatible.
- All playback features and the selected icon remain unchanged.
- GitHub Desktop users can prepare the source and website with `./release.sh --prepare`, then commit and push in the GUI.
