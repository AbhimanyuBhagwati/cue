# Cue

A music player for the iPhone: MP3, FLAC, AAC, ALAC, WAV and AIFF from your own files. One list, one player, a queue you can
move with a finger, and a sound page with an equalizer to draw on. No account, no internet.

<p>
  <img src="docs/songs.jpg" width="24%" alt="The list of songs">
  <img src="docs/player.jpg" width="24%" alt="The player">
  <img src="docs/record.jpg" width="24%" alt="The cover as a record, on black">
  <img src="docs/sound.jpg" width="24%" alt="The sound page with its equalizer">
</p>

<p>
  <img src="docs/queue.jpg" width="24%" alt="The queue">
  <img src="docs/looks.jpg" width="24%" alt="The seven looks">
  <img src="docs/albums.jpg" width="24%" alt="Albums, in the look Night">
  <img src="docs/hifi.jpg" width="24%" alt="The look Hi-fi">
</p>

Pictures from the iPhone simulator, with invented songs.

## Using it

| You want to | Do this |
| --- | --- |
| Put music on the iPhone | On the Mac, open **Cue for iPhone** (in the Applications folder of your home folder) and drop songs or whole folders on it. What is on the phone already is left out. AirDrop and the Files app work too |
| Open the app for seven more days | The button **Renew** in the same window. Apple allows a free account seven days at a time |
| Put a song in the queue | The button at the end of its row. Or swipe the row to the right: it plays next. Or hold a finger on it for everything else |
| Change the queue | In the player, **Queue**. Pull a song by its three lines, swipe it to the left to take it out, tap it to hear it now. What you added comes first, then the rest of the album |
| Change the sound | In the player, **Sound**. Choose a ready-made one, draw on the curve, or push a tile sideways |
| Change the look | The half-black circle beside the search field: Cover, Day, Night, Dark, Black, Mono, Hi-fi |
| See a record | Tap the cover in the player |
| Another song | Swipe the cover to a side |
| Stop after a while | In the player, the three dots, **Sleep timer** |

AirPods: play, pause and skip are Apple's own controls, on the lock screen as well. When the AirPods go out of the ears or are
gone, the music stops.

## How it works

- `Cue/Audio/Sound.c`: everything that must never wait, called by the audio thread: fades, ten equalizer bands, bass, width, the circle.
- `Cue/Audio/Reel.swift`, `Stream.swift`: read the files, about 8 seconds ahead. Songs of an album join without a gap.
- `Cue/Audio/Graph.swift`: Apple's machines behind it: speed and key, the hall, a guard against overload.
- `Cue/Audio/PlayQueue.swift`: what comes next. Plain values, no sound in it, so it can be tested by the ten thousand.
- `Cue/Audio/Tone.swift`: turns ten dots into filters whose sum goes through the dots, and lowers the whole so that nothing overloads.
- `Cue/Library/`: reads names and covers from the files. The library is what lies in the app's folder; nothing else keeps a copy.
- `Cue/Library/Palette.swift`: the seven looks. Every colour of letters is moved until it stands out from its ground by 4.7 to 1.
- `Cue/Views/`: the screens. `PlayerSheet.swift` is one view from the small bar to the whole screen.

## Working on it

    Tools/test.sh               every flow, tapped as a person would, on iOS 27.3 and 26.0
    Tests/run.sh                sound, queue, files and colours, on the Mac, in about a minute
    Tools/simulator.sh          the app in the simulator with 18 invented songs
    Tools/look.sh DEVICE light NAME look-black,record,play,open      one picture into build/looks
    Tools/phone.sh              build, put it on the iPhone, start it
    Tools/phone.sh send FILE …  songs to the iPhone without the Mac app
    Tools/make-mac-app.sh       makes Cue for iPhone.app again, for example after this folder has moved

Never use `devicectl … --remove-existing-content true`: it empties the whole app on the phone.

## What was tried, and what was not

Tried on 28 December 2026, in the simulator on iOS 27.3 and 26.0, by tests that tap, drag and type: playing, the queue (add, move,
take out, clear, undo), playlists, search, albums and artists, the sound page, all looks, the record, going on where one stopped,
adding and deleting. Of 32 quick taps none was lost; of 6 pulls none counted as a tap. On the Mac: joins without a gap, conversion between rates, the
equalizer against its drawing (0.01 dB), damaged files, and two real FLAC files.

Not tried: AirPods, the lock screen, calls and other apps that want to play, the sound by ear, VoiceOver itself, a library of
thousands of songs, how long the battery lasts, Ogg Vorbis files.

What the open player costs, measured in the simulator on the Mac (share of one core): 8 % with the cover, 17 % with the record on
black, 3 % when only the list is open.
