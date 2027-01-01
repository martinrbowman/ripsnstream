# ripsnstream

Turns a Debian 13 machine with an optical drive into a disc ripper and media server. Insert a disc; [Automatic Ripping Machine](https://github.com/automatic-ripping-machine/automatic-ripping-machine) (ARM) rips it, and [Jellyfin](https://jellyfin.org) serves the result.

- One script installs Docker, ARM 2.25.0 and Jellyfin 12.4
- Video becomes H.265, on the Intel GPU when it works, otherwise on the CPU
- Music CDs become 320 kbps MP3
- Keeps audio and subtitles in one language, with subtitles off by default and never burned in

## Requirements

- Debian 13 on x86-64
- An optical drive (a DVD drive cannot read Blu-ray discs)
- Disk space for media, plus about 20 GB free on the system disk for rips in progress
- Root access and an internet connection

Intel graphics are optional. Without a working Intel encoder the installer switches to software encoding, which is much slower. NVIDIA and AMD encoders are not used.

**Tested on:** a 7th generation Intel Core i7 with HD Graphics 630 and a DVD drive. Software encoding, Blu-ray and TV series discs have not been tested on real hardware.

## Before you start

- **Keep this on a trusted home network.** The ARM container runs privileged (full access to the host), its web page starts with a default password, and neither web page uses HTTPS. Do not expose them to the internet.
- **Raw rips are deleted** after a successful transcode. Keeping a better copy later means ripping the disc again.
- **Copy only what you are allowed to.** Bypassing disc copy protection is illegal in some countries, even for your own discs. Check your local law.

## Install

On the Debian machine, as a normal user:

```sh
git clone https://github.com/martinrbowman/ripsnstream.git
cd ripsnstream
su -c "bash scripts/install.sh"     # or: sudo bash scripts/install.sh
```

The installer asks:

| Question | Default | Variable to skip the question |
|---|---|---|
| User that will own the media | owner of the cloned folder | `MEDIA_USER` |
| Media directory | `/home/media` | `MEDIA_DIR` |
| Language to keep (ISO 639-2: `eng`, `fre`, `ger`, `spa`, ...) | `eng` | `MEDIA_LANG` |
| Unattended server: disable suspend and desktop disc auto-mount | yes | `HEADLESS` (`y`/`n`) |

Timezone and Intel GPU are detected. To force an encoder, set `ENCODER=vaapi` or `ENCODER=software`. With `su`, put variables inside the quotes: `su -c "MEDIA_LANG=ger bash scripts/install.sh"`.

The installer finishes by running `scripts/verify.sh`, which encodes a short test clip. It is safe to run again; previous answers become the defaults. Changing the media directory does not move existing files.

## After install

Replace `SERVER` with the machine's name or address.

1. Open ARM at `http://SERVER:8080`, sign in with `admin` / `password`, and change the password.
2. For movie titles, get a free key from [OMDb](https://www.omdbapi.com/apikey.aspx) and click the activation link in their email. In ARM, open Settings > Ripper Settings and paste **only the key** into `OMDB_API_KEY`.
3. Open Jellyfin at `http://SERVER:8096` and finish the setup wizard straight away.
4. Add libraries: Movies `/media/movies`, Shows `/media/tv`, Music `/media/music`.
5. With an Intel GPU: Dashboard > Playback > Transcoding, choose Intel QuickSync (QSV) or VA-API.

## Good to know

- **Unclear disc labels** end up in `unidentified/`. During the 60 second wait at the start of a rip, you can pick the right title in ARM. A title chosen later may still need moving into `movies/` by hand.
- **Ripping the same disc again** can reuse the old, wrong details. Delete the earlier job in ARM first.
- **TV discs** are not numbered by episode. Rename files to `Show (year)/Season 01/Show S01E01.mkv` for Jellyfin.
- **Missing language:** a title with no audio in your chosen language fails, and its raw rip is kept in `/srv/arm/home/media/raw`. Audio tracks without a language tag are dropped.
- **Restart ARM** (`docker restart arm-rippers`) if you edit `arm.yaml` on disk, before saving settings in the web page.

## How it works

| Path | Purpose |
|---|---|
| `/srv/arm`, `/srv/jellyfin` | Settings, databases, logs, rips in progress |
| `/opt/media-server` | Compose files and your answers (`.env`) |
| `<media directory>` | `movies/`, `tv/`, `music/`, `unidentified/` |

[docker/arm/Dockerfile](docker/arm/Dockerfile) adds two things to the stock ARM image: Jellyfin's FFmpeg (the stock image has no Intel VA drivers) and a retry for busy MusicBrainz lookups.

ARM's `arm.yaml` and `abcde.conf` start from the defaults inside the image. The installer manages the transcode settings in `arm.yaml` and leaves your other changes alone.

## License

[MIT](LICENSE) for the files in this repository. ARM, Jellyfin, MakeMKV, FFmpeg, abcde and the other software it installs have their own licenses. MakeMKV is proprietary; ARM fetches its free beta key, or you can enter a purchased one.
