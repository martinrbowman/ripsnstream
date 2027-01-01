# The stock ARM image ships no Intel VA drivers, so hardware encoding fails in it.
# jellyfin-ffmpeg bundles its own libva and drivers.
FROM automaticrippingmachine/automatic-ripping-machine:2.25.0

RUN mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://repo.jellyfin.org/jellyfin_team.gpg.key -o /etc/apt/keyrings/jellyfin.asc \
    && echo "deb [signed-by=/etc/apt/keyrings/jellyfin.asc] https://repo.jellyfin.org/ubuntu jammy main" \
        > /etc/apt/sources.list.d/jellyfin.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends jellyfin-ffmpeg8 \
    && rm -rf /var/lib/apt/lists/* \
    # Linked as plain "ffmpeg": ARM counts running transcodes by process name.
    && ln -s /usr/lib/jellyfin-ffmpeg/ffmpeg /usr/local/bin/ffmpeg \
    && ln -s /usr/lib/jellyfin-ffmpeg/ffprobe /usr/local/bin/ffprobe

# /usr/local/bin comes first in PATH, so abcde finds this wrapper.
COPY --chmod=0755 abcde-musicbrainz-tool /usr/local/bin/abcde-musicbrainz-tool
