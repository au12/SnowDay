# Troubleshooting

## "The share refused access" with no user name

Guest sign-in doesn't work with current SMB servers. The SMB library (libsmb2, inside AMSMB2 4.0.3) signs the
first request after sign-in when the server speaks SMB 3.1.1, and a guest session has no key to sign with, so the
server refuses it. This was reproduced against Samba 4.19 and confirmed by capping the server at SMB 3.0.2, where
guests work.

**Fix:** use a user name and password. On Unraid, add a user and give it access to the share.

## "Can't reach the server"

Snow Day checks whether anything answers on the server's SMB port (445). If nothing does, the server is off,
asleep or on another network. Saves made meanwhile queue up and are sent when it returns.

## A game says its BIOS is missing

PlayStation needs `scph5501.bin` in `Snow Day/bios` on the share. The message names the file and the folder. If
the file is there but "isn't the file the emulator expects", it is a different BIOS version or a damaged copy.

## An archive was skipped

`.zip` and `.7z` files don't say which console they are for. Put them in a folder named after the console
(`SNES`, `N64`, `Game Boy Advance`, and so on). 7z works for cartridges; a 7z that uses PPMd compression
won't open, so repack it with LZMA2 or as a zip.

## Sending a log

`Snow Day/logs/snowday.log` on the share is rewritten when a game is quit and when Home is pressed. Send it as
it is, with `Snow Day/reports/speed-report.txt` if the question is about speed.
