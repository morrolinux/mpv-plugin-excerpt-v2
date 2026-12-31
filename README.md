# MPV-PLUGIN-EXCERPT-v2

This MPV plugin allows you to extract a portion of the video you're watching just by hitting "i" to set the IN point, "o" to set the OUT point and finally pressing "x" to export.

A new file with the same name prefix as the original will be generated in the same directory.

NB: This plugin suports multiple encoding profiles: ACCURATE (CPU encoding), ACCURATE (GPU encoding) and FAST (only muxing, no encoding). The FAST option will export your video segment in the blink of an eye. HOWEVER, it might not be as accurate of a cut as you wish. If you're aiming for frame-accurate cut, **make sure to use the ACCURATE modes with E.**

This fork of the [original project](https://github.com/lvml/mpv-plugin-excerpt) aims to provide a cleaner and bloat-free expirience.

## Commands

|KEY|FUNCTION|
|---|--------|
|`i`|Set the starting marker; overrides the default OSD info behavior (`I` do the same in toggle mode)|
|`o`|Set the end marker|
|`x`|Perform trim|
|`E`|Toggle encoding profile|

## Profiles

|          Profile | Detail |
|-----------------:|--------|
|          **FAST**|No encoding, cutting done instantly aligning to nearest keyframes; if `ffprobe` is available then markers are guaranteed to be within the actual range cut|
|**ACCURATE (CPU)**|Encoding through CPU (alway supported), video cut exactly on markers|
|**ACCURATE (GPU)**|Encoding through GPU (if supported, much faster than CPU), video cut exactly on markers|

The last selected profile is remembered in `excerpt.state.json`, stored in `~/.local/state/mpv/` (mpv 0.36 or later) or in `~/.config/mpv/` (older versions). Delete it to go back to the default profile.

## Installation

Nothing special, copy the `excerpt.lua` script in the mpv scripts folder.

```bash
mkdir -p ~/.config/mpv/scripts
wget -O ~/.config/mpv/scripts/excerpt.lua "https://raw.githubusercontent.com/morrolinux/mpv-plugin-excerpt-v2/refs/heads/master/excerpt.lua"
```

## Base requirements

- `ffmpeg` (mandatory)

## Requirements for HW encoding using the GPU

- `ffprobe` needed for FAST profile reliable cut (set `USE_FFPROBE = false` to ignore this)
- `pciutils` needed for auto-selection of GPU encoder
- `cuda` if you're using an NVIDIA GPU or
- `intel-vaapi-driver`, `intel-media-driver` or any other appropriate package depending on your model, if you're using an INTEL GPU. See [this page](https://wiki.archlinux.org/title/Hardware_video_acceleration) for more info.
