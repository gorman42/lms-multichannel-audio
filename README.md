# LMS Multichannel & Bitstream Audio Plugin (`v1.3.0`)

`MultichannelAudio` is a Lyrion / Logitech Media Server (LMS 9.0+) plugin that unlocks discrete multichannel LPCM (up to 7.1) and raw IEC 61937 HDMI bitstream passthrough (Dolby Digital Plus / E-AC-3 Atmos, Dolby TrueHD / TrueHD Atmos, and DTS-HD Master Audio / Auro-3D).

Discrete multichannel LPCM (`mch`) and HDMI bitstream passthrough (`ec3`, `thd`, `dtshd`) require the companion **[squeezelite-multichannel](https://github.com/gorman42/squeezelite-multichannel)** player build—upstream Squeezelite is stereo-only and does not advertise multichannel or bitstream capabilities. Standard stereo Squeezebox and Squeezelite players remain fully supported and automatically receive 2-channel FLAC downmixes.

---

## What's New in v1.3.0

- **Multichannel Non-Atmos TrueHD Bitstreaming (`Format/Wrapper.pm`):** Classifies 5.1/7.1 non-Atmos Dolby TrueHD streams as `thd` (`[TrueHD]`) alongside Dolby TrueHD Atmos (`[Atmos]`), routing them directly over HDMI passthrough (including zero-`ffmpeg` `mka://` streaming on `.mka` files) instead of transcoding to multichannel FLAC on the server. *(Existing non-Atmos TrueHD files already indexed as `mchflc` in `library.db` will update to `thd` once rescanned.)*
- **Per-Format HDMI Passthrough Controls (`Settings.pm`, `basic.html`, `strings.txt`, `Plugin.pm`):** Renames the per-player master toggle to **Allow HDMI Passthrough** and reveals dynamic **TrueHD**, **EAC3**, and **DTS-HD** sub-checkboxes (all enabled by default) when checked, allowing tailored passthrough for hardware with partial codec support (such as Dolby-only TVs, soundbars, or AVRs).
- **Three-Tier Playback & Multichannel LPCM Fallback (`Plugin.pm`, `custom-convert.conf`):** When HDMI passthrough is disabled or unsupported for a bitstream codec (`thd`, `ec3`, `dtshd`), players or sync groups that support multichannel LPCM (`mch >= 3`) now receive discrete multichannel FLAC decoded via `ffmpeg` and capped to `min(track_channels, Maximum LPCM Output Channels)` before falling back to 2-channel stereo FLAC.
- **Exact Base-URL Prefix Verification for `.mka` Virtual Tracks (`Format/Wrapper.pm`, `Plugin.pm`):** Adds `isVirtualChildOfBaseUrl()` to verify the exact normalized base URL before `#` when purging `.mka` virtual chapter tracks during rescans and deletions, preventing `%20` (spaces) and `_` (underscores) in filenames from acting as SQLite `LIKE` wildcards against sibling `.mka` albums in the same folder.
- **Legacy URL Cleanup (`ProtocolHandler/ProtocolHandler_Matroska.pm`):** Removes unused pre-`v1.2.2` byte-offset fragment (`#start-end-tN`) and query-string (`type=...`) URL fallback branches.

---

## Requirements

- **Lyrion Music Server (LMS) 9.0+**
- **`ffmpeg` & `ffprobe`** installed on the LMS host (used for multichannel LPCM and stereo FLAC fallback transcoding/resampling, `.m4a`/`.mp4` stream transmuxing, and non-MKA multichannel stream probing; if `ffprobe` is installed outside `PATH`, configure its path under **Settings > Advanced > Multichannel & Bitstream Audio**).
- **Players:**
  - **Multichannel / Bitstream Endpoints:** Requires **[squeezelite-multichannel](https://github.com/gorman42/squeezelite-multichannel)** connected to an HDMI AVR/processor or multichannel DAC. That build advertises the SlimProto `HELO` capability tokens (`mch`, `ec3`, `thd`, `dtshd`) that this plugin uses to negotiate LPCM and raw IEC 61937 bitstream delivery.
  - **Stereo / Legacy Players:** Standard Squeezebox hardware and upstream Squeezelite players work automatically with no extra configuration and receive 2-channel FLAC downmixes (resampled automatically for S/PDIF-limited players when required).

---

## Installation

### Repository Installation (Recommended)
Add the following repository URL in LMS under **Settings > Manage Plugins > Additional Repositories**:
```
https://raw.githubusercontent.com/gorman42/lms-multichannel-audio/main/repo.xml
```

### Manual Installation
1. Download `MultichannelAudio-1.3.0.zip` from the [Releases](https://github.com/gorman42/lms-multichannel-audio/releases/tag/v1.3.0) page.
2. Unzip into your LMS `Plugins` directory (e.g. `/var/lib/squeezeboxserver/Plugins/MultichannelAudio` on Debian/Ubuntu, or `<LMS_Data_Dir>/Plugins/MultichannelAudio` on Docker, macOS, and Windows).
3. Restart Lyrion / Logitech Media Server:
   `sudo systemctl restart lyrionmusicserver` (or `sudo systemctl restart squeezeboxserver`)

---

## Core Capabilities

- **Pure-Perl Matroska (`.mka`) & MP4/M4A Parsing:** Complete EBML/Matroska demuxer and ISO BMFF (`moov -> udta -> meta -> ilst`) parser written in pure Perl without requiring `mkvmerge`, including an ETSI TS 102 366 / TS 103 420 bit-level BSI/JOC parser for Dolby Digital Plus + Dolby Atmos (`ec3`) identification and a stereo fast path that bypasses `ffprobe` for 1- and 2-channel `.flac` and `.m4a`/`.mp4` files.
- **Embedded Artwork & "View Tags" Integration:** Extracts embedded `.mka` and `mp4a-A9` `.m4a` cover art during library scans and hooks `Slim::Utils::ImageResizer::resize` and `Slim::Menu::TrackInfo::tagDump` so artwork precaching and **More > More Info > View Tags** (including per-chapter tags on multi-chapter `.mka` albums) work natively despite `Audio::Scan` lacking Matroska or `mp4a-A9` support.
- **Instant Seeking (`Cues` + Binary Cluster Search) & Gapless Chapters:** Reads Matroska `Cues` elements when present and falls back to binary `Cluster` header search + header-only block skipping when `Cues` are absent, providing fast random chapter selection and seeking while preserving bit-accurate gapless chapter transitions and syncword alignment (`0xF8726FBA` for TrueHD, `0x0B77` for E-AC-3) on non-contiguous jumps.
- **Custom Protocol Handler (`mka://`):** Streams raw elementary bitstream frames directly to `squeezelite-multichannel` over HTTP/SlimProto (`-` zero-process passthrough) or pipes them via stdin (`# I`) into `ffmpeg` for multichannel LPCM or stereo FLAC fallback.
- **Separated Transcoding & Resampling Engine (`custom-convert.conf`):**
  - `# I` (Stdin/Protocol Stream) rules handle `mka://` virtual chapter streams for raw bitstream passthrough, stereo `.mka` playback, and LPCM/stereo FLAC fallback.
  - `# FT` (Local File) rules handle standalone `.mka`, `.m4a`/`.mp4`, and multichannel `.flac` files with time-range seeking (`-ss` / `-t`).
  - `D:{RESAMPLE=-ar %d}` capability on all FLAC downmix rules automatically resamples high-rate (e.g., 96 kHz) multichannel sources to 48 kHz for S/PDIF-limited hardware players.

---

## Settings & Bitstream Routing

Configure the plugin in LMS under **Settings > Advanced > Multichannel & Bitstream Audio**.

### Global Settings
- **ffprobe Binary Path:** Executable name or full path to `ffprobe` (default: `ffprobe`).
- **Append Format Tags to Track Titles:** Off by default. When enabled, appends `[Atmos]`, `[TrueHD]`, `[E-AC-3]`, `[DTS-HD MA]`, `[Auro-3D]`, `[5.1]`, or `[7.1]` to multichannel track titles during library scans (requires a full library rescan to take effect).

### Per-Player Controls
Only connected players advertising multichannel or bitstream capabilities (`mch`, `ec3`, `thd`, `dtshd`) appear in the settings list; standard stereo players are hidden and automatically receive 2-channel FLAC downmixes.

- **Enable Multichannel & Bitstream Routing:** Master switch for multichannel LPCM and HDMI passthrough on that player (default: ON).
- **Allow HDMI Passthrough:** Master switch for raw IEC 61937 HDMI bitstream passthrough (default: ON). When ticked, dynamically reveals individual format checkboxes for the codecs advertised by that player (all ON by default):
  - **TrueHD:** Dolby TrueHD and Dolby TrueHD Atmos (`thd`).
  - **EAC3:** Dolby Digital Plus / E-AC-3 and E-AC-3 Atmos (`ec3`).
  - **DTS-HD:** DTS-HD Master Audio and Auro-3D (`dtshd`).
- **Maximum LPCM Output Channels:** Caps discrete LPCM channel output (`Auto`, `2.0 Stereo Downmix Only`, `5.1 (6 Channels)`, or `7.1 (8 Channels)`).

### Three-Tier Playback & Sync-Group Fallback
For every multichannel or bitstream track, the plugin evaluates the active player (or the capability intersection of all members in a synchronized group) and selects the highest supported tier:

1. **Native HDMI Bitstream Passthrough:** Used for `thd`, `ec3`, and `dtshd` tracks when every player in the group advertises that codec and has both **Allow HDMI Passthrough** and that specific codec checkbox enabled.
2. **Discrete Multichannel LPCM FLAC Fallback:** Used for `mchflc` tracks, and for any bitstream track whose codec is unchecked or unsupported on the player/group, whenever every player in the group supports multichannel LPCM (`mch >= 3` and **Maximum LPCM Output Channels** is not set to `2.0 Stereo Downmix Only`). Bitstream tracks are decoded via `ffmpeg` to uncompressed-level FLAC (`-compression_level 0`) capped to `min(track_channels, effective_max_channels)`—for example, a 7.1 DTS-HD track on a Dolby-only endpoint capped at 5.1 is delivered as 6-channel LPCM FLAC.
3. **2-Channel Stereo FLAC Fallback:** Used whenever a player (or any member of a sync group) is stereo-only, disabled, or set to `2.0 Stereo Downmix Only`, preventing raw bitstream leakage and preserving synchronized multi-room playback.

---

## Supported Formats

| Container / Extension | Codec Payload | Native Multichannel / Bitstream Mode | Fallback Modes |
| :--- | :--- | :--- | :--- |
| `.mka` (single & chaptered) | Dolby TrueHD & TrueHD Atmos | Raw Passthrough (`mka://`, `# I`) | Multichannel LPCM FLAC or 2ch Stereo FLAC (`# I` / `# FT`) |
| `.mka` (single & chaptered) | Dolby Digital Plus (E-AC-3 & E-AC-3 Atmos) | Raw Passthrough (`mka://`, `# I`) | Multichannel LPCM FLAC or 2ch Stereo FLAC (`# I` / `# FT`) |
| `.mka` (single & chaptered) | DTS-HD Master Audio / Auro-3D | Raw Passthrough (`mka://`, `# I`) | Multichannel LPCM FLAC or 2ch Stereo FLAC (`# I` / `# FT`) |
| `.mka` (single & chaptered) | Multichannel FLAC (`A_FLAC`, 5.1 / 7.1) | Direct `mka://` -> LPCM FLAC (`# I`) | 2ch Stereo FLAC + Resample (`# I`) |
| `.m4a` / `.mp4` | E-AC-3 / DTS-HD MA / Dolby TrueHD | Transmux (`# FT`) | Multichannel LPCM FLAC or 2ch Stereo FLAC + Resample (`# FT`) |
| `.flac` | Multichannel LPCM (5.1 / 7.1) | Native LPCM | 2ch Stereo FLAC + Resample |

---

## Plugin Architecture

```
MultichannelAudio/
├── Plugin.pm                          # Main plugin initialization, three-tier routing, sync-group intersection & LMS hooks
├── Settings.pm                        # Web UI global & per-player capability/passthrough settings controller
├── install.xml                        # LMS plugin manifest (v1.3.0)
├── strings.txt                        # Localized UI strings & setting descriptions
├── custom-convert.conf                # Transcoding, bitstream passthrough & resampling rules
├── custom-types.conf                  # MIME type mappings for MKA, E-AC-3, TrueHD, DTS-HD
├── Format/
│   ├── MP4.pm                         # Pure-Perl MP4/M4A stream inspector, ilst tag & covr artwork parser
│   ├── Matroska.pm                    # Pure-Perl Matroska EBML parser, E-AC-3 JOC parser & binary cluster searcher
│   └── Wrapper.pm                     # Multichannel wrapper format parser & MKA/MP4 cover art extractor
├── HTML/EN/plugins/MultichannelAudio/
│   └── settings/basic.html            # LMS Web UI settings template with dynamic HDMI passthrough format toggles
└── ProtocolHandler/
    └── ProtocolHandler_Matroska.pm    # Pure-Perl mka:// stream handler & gapless chapter engine
```

---

## Verified Compatibility & Testing

Full end-to-end verification completed across both multichannel HDMI endpoints (running `squeezelite-multichannel`) and stereo / legacy hardware endpoints:

- **Multichannel & Bitstream Endpoints:** Verified discrete 7.1 LPCM, Dolby TrueHD / TrueHD Atmos, E-AC-3 / E-AC-3 Atmos (standalone and chaptered `.mka` with embedded cover art), and DTS-HD MA / Auro-3D playback, seeking, track skipping, gapless multi-chapter `.mka` album transitions, and selective per-codec HDMI passthrough toggling with multichannel LPCM fallback.
- **Stereo & S/PDIF-Limited Endpoints (Squeezebox 2, DAC 32, WiiM Amp):** Verified automatic 2-channel FLAC downmixing, seeking, track skipping, chaptered `.mka` playback/seeking, and automatic 96 kHz -> 48 kHz resampling for optical S/PDIF (Squeezebox 2) across DTS-HD MA (`.m4a`), E-AC-3 (`.m4a` & `.mka`), standalone & chaptered TrueHD Atmos (`.mka`), and multichannel FLAC.
- **Mixed Multi-Room Sync Groups:** Verified synchronized playback between Atmos/bitstream-capable endpoints and stereo-only endpoints, cleanly falling back to stereo FLAC for the group without raw bitstream leakage.

---

## Changelog (Previous Versions)

### v1.2.9
- **Pre-Distribution Polish, 32-Bit Safety & Log/Settings Refinements (`Plugin.pm`, `Settings.pm`, `Format/Matroska.pm`, `Format/MP4.pm`, `Format/Wrapper.pm`, `ProtocolHandler/ProtocolHandler_Matroska.pm`, `basic.html`, `install.xml`, `README.md`):**
  - Replaces 64-bit integer shifts in `@EBML_SIGNED_BIAS` with IEEE-754 floating-point powers (`2.0**N - 1`) for 32-bit Perl compatibility on 5–8 byte EBML-laced frame deltas, removes unreferenced EBML ID constants, and uses named `Format::Matroska::ID_*` constants in `ProtocolHandler_Matroska::sysread()`.
  - Replaces string `eval` native class loading with `require`, localizes `$@` across internal `eval` probes, and sorts tag keys before `uc()` case-folding for deterministic scan precedence.
  - Resolves `ffprobe`/`ffmpeg` upfront with single-warning caching when missing, adds binary pipe mode (`binmode`) on `ffprobe` JSON reads, and moves routine per-track/per-chapter classification and stream-open logs from `INFO` to `DEBUG`.
  - Guards per-player settings saves by hardware capability so hidden controls cannot overwrite saved preferences, adds setting hover tooltips and undefined-name guards in the Web UI, aligns `<creator>` to `gorman42`, and documents host/player requirements.

### v1.2.8
- **Maintenance & Parser/I/O Clean-Up (`Plugin.pm`, `Format/Matroska.pm`, `Format/MP4.pm`, `Format/Wrapper.pm`, `ProtocolHandler/ProtocolHandler_Matroska.pm`):**
  - Adds explicit top-level `Format::Matroska` and `Format::MP4` module imports in `Plugin.pm` and removes redundant deferred `require` loading in **View Tags**.
  - Removes unused `SEEK_CUR` import and strips leading UTF-8 BOM (`0xFEFF`) characters in `Format/Matroska.pm` (`_decode_str`) for parity with `Format/MP4.pm`.
  - Eliminates redundant `stat()` syscalls during `.mka` stream metadata lookups (`_cached_meta`) and forwards pre-checked `file_size` across `.mka` and `.m4a` cover-art and tag extraction helpers.

### v1.2.7
- **Timeout-Free, Per-Player Gapless `.mka` Chapter Transitions (`ProtocolHandler/ProtocolHandler_Matroska.pm`, `Plugin.pm`):** Replaces the fixed 15-second chapter-EOF contiguity timeout with per-player (sync-master-aware) chapter-EOF tracking tied directly to SlimProto `strm` `'q'`/`'f'` flush notifications and track-type switches. Preserves bit-accurate gapless chapter playback across large Squeezelite `-b` stream buffers, low-bitrate VBR TrueHD passages, 768 kbps E-AC-3 Atmos streams, and arbitrarily long pauses, while re-aligning cleanly on TrueHD Major Sync (`0xF8726FBA`) or E-AC-3 syncwords (`0x0B77`) after manual skips, stops, or mid-chapter seeks.
- **Exact Chapter-Boundary Frame Snapping & Handoff Logging (`ProtocolHandler/ProtocolHandler_Matroska.pm`):** Snaps contiguous chapter start timestamps to the preceding chapter's exact `end_ns` to prevent sub-millisecond boundary rounding gaps or overlaps, and logs `contiguous` and `sync` flags on every `Direct-streaming MKA` stream open.

### v1.2.6
- **Scanner I/O & Memory Optimization (`Format/Matroska.pm`, `Format/MP4.pm`, `Format/Wrapper.pm`):** Seek-based Matroska `Attachments` inspection records exact `cover_len` without reading multi-MB image payloads during library scans; `cover_only` fast paths accelerate `ImageResizer` artwork extraction; single-`read` MP4 `ilst` item parsing and `stat`-keyed (`path|size|mtime`) caches eliminate redundant file opens, per-chapter `stat()` syscalls, and in-memory cover art retention.
- **Unified ISO BMFF Stream Inspector (`Format/MP4.pm`, `Format/Wrapper.pm`, `Plugin.pm`):** Consolidates ISO BMFF `stsd`/`esds`/`alac`/AAC `AudioSpecificConfig` inspection into `Format::MP4->peek_info()` with a bounded `stat`-keyed cache shared across scanning, artwork extraction, and **View Tags**.
- **Matroska Streaming Hot-Path Optimization (`ProtocolHandler/ProtocolHandler_Matroska.pm`):** Replaces per-block `tell()` and backward `seek()` syscalls with forward-only `preroll_done` gating and constant syncword matching, reducing streaming syscall overhead while preserving bit-accurate gapless chapter transitions and TrueHD (`0xF8726FBA`) / E-AC-3 (`0x0B77`) syncword alignment.
- **Tag Normalization, Parser Hardening & Hook Lifecycle (`Plugin.pm`, `Format/Wrapper.pm`, `Format/MP4.pm`, `Format/Matroska.pm`):** Expands classical/Picard/Matroska tag aliases, splits `"N/M"` track strings into `TRACKNUM` + `TRACKTOTAL`, normalizes boolean `COMPILATION` strings, strips leading UTF-8/UTF-16 BOMs and wildcard `REPLAYGAIN_*`/`R128_*`/`ITUNNORM` tags on bitstreams, follows chained Matroska `SeekHead` pointers, finalizes `Cues` timestamps using `TimecodeScale`, and cleanly restores `%Slim::Formats::tagClasses` on plugin shutdown/re-init.

### v1.2.5
- **Pure-Perl MP4/M4A Metadata & Artwork Parser (`Format/MP4.pm`):** Parses ISO BMFF `moov -> udta -> meta -> ilst` atoms directly in pure Perl—including standard iTunes atoms (`©wrk`/`WORK`, `©mvn`/`MOVEMENTNAME`, `©grp`/`GROUPING`, `©wrt`/`COMPOSER`, `trkn`, `disk`, `gnre`), freeform `----:com.apple.iTunes:*` tags (`SUBTITLE`, `MUSICBRAINZ_*`), multi-value `data` atoms, and embedded `covr` artwork extraction—giving `mp4a-A9` DTS-HD MA / Auro-3D `.m4a` files full Lyrion schema parity without triggering `Audio::Scan` C/XS `bad esds box` errors.
- **Unified Multi-Value Tagging (`Format/Matroska.pm`, `Format/MP4.pm`, `Format/Wrapper.pm`):** Preserves multi-value contributor, genre, and MusicBrainz ID arrayrefs end-to-end across both `.mka` and `.m4a`/`.mp4` containers rather than flattening or overwriting repeated tags.
- **Embedded Artwork & Native-Parity "View Tags" for `mp4a-A9` (`Plugin.pm`):** Extends the `Slim::Utils::ImageResizer::resize` hook to extract embedded `covr` art for `skip_native` MP4/M4A files, and upgrades the `Slim::Menu::TrackInfo::tagDump` fallback to display clean raw MP4 atom keys (`AART`, `ALB`, `WRK`, `MVN`, `WRT`, `COVR`, etc.) and `[ Val1, Val2 ]` multi-value formatting without `ffprobe` container noise or duplicate keys.

### v1.2.4
- **Pure-Perl `.m4a`/`.mp4` Stereo Fast Path (`Format/Wrapper.pm`):** Adds `_peekMp4Info()` to seek past `mdat` and inspect `moov -> trak -> mdia -> minf -> stbl -> stsd`, bypassing `ffprobe` for single-track 1- or 2-channel AAC/ALAC/MP3 `.m4a`/`.mp4` files and routing them directly to native LMS tagging.
- **Zero-Tradeoff `bad esds box` Guard (`Format/Wrapper.pm`):** Skips redundant `$native->getTag()` calls specifically on `mp4a` containers carrying non-AAC/MP3 `esds` `objectTypeIndication` (such as `0xA9` DTS-HD MA / Auro-3D muxed in `.m4a`) where `Audio::Scan` aborts, while preserving native `Audio::Scan` artwork and tag lookups on all other multichannel/immersive containers.

### v1.2.3
- **"View Tags" Fallback & Chapter Tag Inspection (`Plugin.pm`):** Hooks `Slim::Menu::TrackInfo::tagDump` and `Slim::Menu::TrackInfo::menu` in memory (leaving native `Audio::Scan` untouched on standard files) so **More > More Info > View Tags** works for `.mka` files (including per-chapter tags on multi-chapter `mka://#start-end` tracks) and `mp4a-A9` DTS-HD MA / Auro-3D `.m4a` files where `Audio::Scan` fails.
- **Hierarchical Matroska Tagging (`Format/Matroska.pm`):** Resolves `TargetTypeValue` album-level (`>= 50`) vs. track-level (`< 50`) tags (mapping `T=50` `TITLE`/`ARTIST`/`PART_NUMBER` to `ALBUM`/`ALBUMARTIST`/`DISCNUMBER` while preserving compatibility with flat taggers) and ignores attachment-targeted tags (`TagAttachmentUID`).
- **Full Lyrion Canonical Tag Normalization & Bitstream ReplayGain Safety (`Format/Wrapper.pm`):** Normalizes standard Lyrion aliases (`ALBUMARTIST`, `DISC`/`DISCC` splitting, `YEAR`, `TRACKNUM`, `DISCSUBTITLE`, `LYRICS`, `MUSICBRAINZ_*`, `RELEASETYPE`), passes through custom contributor roles, and strips all ReplayGain tags (`REPLAYGAIN_*`, `ITUNNORM`) from bitstream formats (`truehd`, `eac3`, `ac3`, `dts`) to prevent AVR passthrough noise.

### v1.2.2
- **Initial Public Release:** Introduced discrete multichannel LPCM (up to 7.1) and raw IEC 61937 HDMI bitstream passthrough (E-AC-3 Atmos, TrueHD Atmos, DTS-HD MA / Auro-3D), pure-Perl Matroska (`.mka`) parsing with E-AC-3 JOC detection, `Cues`/binary-search seeking, gapless `mka://` chapter streaming, embedded `.mka` cover art rendering, separated `# I` / `# FT` transcoding with S/PDIF resampling, and automatic stereo downmix fallback for stereo players and mixed sync groups.

---

## License

Released under the GNU General Public License v3 (GPLv3).
