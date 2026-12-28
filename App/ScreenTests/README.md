# Screen tests

They open Gleeman on two simulators and tap through it as a person would: the first run, playing, skipping, speed, the sleep
timer, marks, places kept, search, and every main screen in light and dark.

    App/ScreenTests/run.sh                    # all of them
    App/ScreenTests/run.sh ListeningTests     # one group

One simulator is an iPhone 17 as it comes. The other is the smallest iPhone, with the largest text and Reduce Motion on. Both are
made the first time and used for nothing else.

Pictures of every screen, and Apple's accessibility findings for each, are left in `build/screens-results`.

- The book is the Walden sample that comes with the app, so nothing is fetched.
- Things are found by the names VoiceOver reads. A test that cannot find a button may mean VoiceOver cannot either.
- The accessibility findings are listed, not failed on. The pictures are for looking at: no test says whether a screen looks right.
- Not covered: CarPlay, headphones, the lock screen, how anything sounds, servers, and buying Pro.
