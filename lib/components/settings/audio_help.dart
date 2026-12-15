import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:rumble/components/settings/setting_help.dart';

// The words behind the (i) buttons of the audio settings. Keep them simple and
// check them against what the audio code really does.

const _nextConnect = 'A change counts from the next time you connect.';

const inputDeviceHelp = SettingHelp('The microphone Rumble listens to.', [
  '"Default Input" uses whatever your device uses.',
  'Nobody can hear you? Pick your microphone here.',
  _nextConnect,
]);

const inputGainHelp = SettingHelp(
  'Makes your microphone louder or quieter before your voice is sent.',
  [
    'Friends say you are too quiet: turn it up.',
    'Friends say you sound scratchy or distorted: turn it down.',
    'Rumble also evens out your volume by itself, so small changes can be '
        'hard to hear.',
  ],
);

const micTestHelp = SettingHelp(
  'The bar jumps when your microphone hears you.',
  [
    'It only works while you are connected to a server.',
    'Nothing moves while you talk? Try another input device.',
  ],
);

const qualityHelp = SettingHelp(
  'How much detail of your voice is sent. More detail needs more internet.',
  [
    'Slow or mobile internet, or friends hear you stutter: turn it down.',
    'Good internet and you want to sound as clear as you can: turn it up.',
    'Example: at 72 kb/s, one hour of talking sends more than 32 MB.',
    _nextConnect,
  ],
);

const packetHelp = SettingHelp(
  'Your voice travels in small parcels. This is how much talking goes into '
  'each one.',
  [
    '10 ms: your voice arrives soonest, but many parcels are sent.',
    '40 ms: fewer parcels, which is easier on a weak connection. Friends hear '
        'you a tiny bit later, and a lost parcel takes more of your word '
        'with it.',
    'Not sure? Keep 10 ms.',
    _nextConnect,
  ],
);

const echoCancellationHelp = SettingHelp(
  'A friend\'s voice comes out of your speaker and slips back into your '
  'microphone, so they hear themselves. Echo cancellation (AEC) tries to catch '
  'it before it is sent back.',
  [
    'Friends hear themselves, or you use a speaker: leave it on.',
    'You use headphones: with push to talk you can turn it off, there is '
        'hardly any echo.',
    'Voice activated and Always send keep it on.',
    'Friends say you cut out or sound strange: turn it off.',
    'It only catches what Rumble plays, not other apps.',
    'It starts switched on. Rumble remembers if you turn it off.',
    if (kDebugMode)
      'To see how well it works, hold (or right-click) the AEC button while '
          'connected.',
  ],
);

const pttStartDelayHelp = SettingHelp(
  'A short wait between pressing the talk button and your voice being sent.',
  [
    'Example: at 100 ms you press, and sending starts 0.1 seconds later. What '
        'you say in that moment is not heard.',
    'Friends hear your key or button click: turn it up a little.',
    'Your first word gets cut off: turn it down.',
    'A tap shorter than this wait sends nothing.',
  ],
);

const pttHoldHelp = SettingHelp(
  'How long your microphone stays open after you let go of the talk button.',
  [
    'Example: at 200 ms you let go, and Rumble keeps sending for another 0.2 '
        'seconds.',
    'Your last word gets cut off: turn it up.',
    'Friends hear noises after you have finished: turn it down.',
  ],
);

const outputDeviceHelp = SettingHelp(
  'The speaker or headphones Rumble plays through.',
  [
    '"Default Output" uses whatever your device uses.',
    'You hear nobody? Pick your headphones or speaker here.',
    _nextConnect,
  ],
);

const outputVolumeHelp = SettingHelp('How loud you hear everyone else.', [
  'Everyone is too quiet: turn it up. Too loud: turn it down.',
  'It only changes what you hear, not how others hear you.',
]);

const volumeIndicatorHelp = SettingHelp(
  'A circle inside the ring around the microphone that grows with your voice while it goes out.',
  ['Turn it on to see at a glance that your microphone picks you up.'],
);

const jitterBufferHelp = SettingHelp(
  'Sound that Rumble gets ready before playing it, like a short waiting line.',
  [
    'Voices stutter or crackle: turn it up.',
    'Example: at 200 ms you hear friends about 0.2 seconds later, with more '
        'room to cover hiccups.',
    'Sound is clean and you want quicker back-and-forth: turn it down.',
  ],
);

const outputDelayHelp = SettingHelp(
  'How much sound your device takes for the speaker in one go.',
  [
    '"Default" lets your device decide. That is best for most people.',
    'Still crackling after raising the Jitter Buffer: try a higher value. You '
        'will hear others a little later.',
    'Keep it lower than the Jitter Buffer, or the sound can get choppy.',
    _nextConnect,
  ],
);

const transmissionModeHelp = SettingHelp(
  'When your microphone is sent to the others.',
  [
    'Push to talk: only while you hold the button or key.',
    'Voice activated: whenever someone near your microphone speaks. It cannot '
        'tell your voice from another one in the room.',
    'Always send: all the time, also when you are silent.',
    'Voice activated: with a minimum level, quieter voices in the room are '
        'left out.',
    'Change it quickly with the button next to the talk button.',
    'Muting yourself stops it in every mode.',
    'Voice activated and Always send: hold the big button (or the talk key) '
        'to be silent while you hold it, as for a cough. Nobody sees you as '
        'muted. A short tap mutes you until you tap again.',
  ],
);
