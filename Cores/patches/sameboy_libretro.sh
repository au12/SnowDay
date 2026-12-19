# The libretro core embeds SameBoy's own boot ROMs, which are assembled from source first with RGBDS
# (brew install rgbds). They are SameBoy's free replacements, not Nintendo's.
command -v rgbasm > /dev/null || { echo "RGBDS is needed (brew install rgbds)"; exit 1; }
make bootroms -j4 CC=cc
