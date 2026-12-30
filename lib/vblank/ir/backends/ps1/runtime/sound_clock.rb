# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # When the sound program runs, and when it hears what the game asked for.
          #
          # ### It runs from the interrupt
          #
          # The sound program wakes at every vertical blank, from the blank's interrupt, so a song
          # plays on through a pass that takes many frames. A wake is everything sound does in a
          # frame: the recordings' count, the music and the sound effects, the voices' fades, and
          # the voices started and let go, told to the chip.
          #
          # ### It hears a pass at the pass's end
          #
          # A sound request is not acted on where the game makes it. It is kept in a queue
          # (rt_sound_send), and the queue is applied at the blank that ends the pass, before that
          # blank's wake, as the interpreter stamps a pass's requests
          # (IR::SoundTimeline#plain_stamp_frame). So the wakes of a long pass's earlier blanks
          # hear nothing of it. A request with `now: true` in a game with no timer applies
          # the queue and plays at once (rt_sound_play_here), where the game's code reaches it. On
          # a timer it joins the queue with the line it was sent on (DriverTimer's
          # rt_sound_send_now).
          #
          # ### Who may run it
          #
          # The blank that ends a pass is served by the game's own code, after the picture is shown
          # (rt_sound_frame), since the page trade must not wait for the music. From the moment the
          # pass goes to sleep (ENDING, Frame#emit_end_lines_store) the interrupt only counts
          # blanks. LOCK holds the interrupt off the player the same way while the game's code is in
          # it mid-pass. A blank held off is served by the next interrupt, or at the pass's end.
          module SoundClock
            QUEUE = "rt sound queue" # The requests waiting: each a routine's address, then its a0 and a1
            QUEUED = "rt sound queued" # How many there are
            LOCK = "rt sound lock" # 1 while the game's own code is in the sound program
            # 1 from a pass going to sleep until its end has been served.
            ENDING = "rt sound ending"
            STARTED = "rt sound started" # 1 once the first pass's end has been served
            DONE = "rt sound done" # Blanks of this pass the interrupt has served
            LEVEL = "rt sound level" # The music volume as the last pass left it, which the player reads
            OWN_STATE = "rt sound own" # The record of the game's own sound being played

            REQUEST_BYTES = 12
            # The most requests a pass keeps before they are applied early. A game sends a handful;
            # one that sends more has them heard sooner, and none is dropped. A game on its sound
            # driver's timer keeps more before it does (DriverTimer::MOST_REQUESTS).
            MOST_REQUESTS = 32

            # The routines a request can name, each sent through a stub of its own,
            # "<routine>_sent".
            SENT = %w[rt_music_play rt_music_stop rt_music_hold_tune rt_music_release_tune rt_music_play_from_list
                      rt_sfx_play rt_own_sound].freeze
            # ...and those a request with `now: true` names, each through "<routine>_here".
            HERE = %w[rt_music_play_now rt_music_play_from_list_now rt_sfx_play_now].freeze
            # What the game's own code does to the recordings and the chip mid-pass, with no
            # interrupt between, each through "<routine>_unbroken".
            UNBROKEN = %w[rt_recordings_play rt_recordings_stop rt_sound_on].freeze

            module_function

            # +timer+ for a game whose sound driver names one, whose requests carry their moment
            # (DriverTimer).
            def reserve(memory, timer: false, stamps_calls: false, keeps_step: false, counts_shape_frames: false)
              [QUEUED, LOCK, ENDING, STARTED, DONE, LEVEL, OWN_STATE].each { |name| memory.reserve(name, 4) }
              memory.reserve(QUEUE, timer ? DriverTimer::MOST_REQUESTS * DriverTimer::REQUEST_BYTES : MOST_REQUESTS * REQUEST_BYTES)
              return unless timer

              DriverTimer.reserve(memory, stamps_calls: stamps_calls, keeps_step: keeps_step,
                                          counts_shape_frames: counts_shape_frames)
            end

            def emit(asm, memory, songs:, samples:, effects:, level_from: nil, timer: nil)
              at = ->(name) { Runtime.at(memory, name) }
              plays_on = memory.reserved?(Sound::LOGGED_AT_HALT)
              emit_stubs(asm, songs, effects, memory.reserved?(Music::TUNE_HELD))
              if timer
                DriverTimer.emit(asm, memory, timer, songs: songs, effects: effects, level_from: level_from)
                emit_timer_blank(asm, at)
                emit_timer_frame(asm, at, samples, plays_on: plays_on)
              else
                emit_send(asm, at)
                emit_apply(asm, at, level_from)
                emit_blank(asm, at)
                emit_frame(asm, at, samples, plays_on: plays_on)
              end
              emit_play_here(asm, at, songs, effects) unless timer
              emit_unbroken(asm, samples)
              emit_own_sound(asm, memory, songs)
              emit_wake(asm, songs, samples)
              emit_stopping(asm, at)
            end

            def routine_made?(name, songs, samples, effects)
              case name
              when /\Art_music/ then songs
              when /\Art_sfx/ then songs && effects.positive?
              when /\Art_recordings/ then samples
              else true
              end
            end

            # rt_sound_send(t0 = a routine, a0 and a1 what it is handed): the request kept for the
            # pass's end. A full queue is applied first, with the interrupt held off the player.
            def emit_stubs(asm, songs, effects, holds)
              SENT.each do |routine|
                next unless routine_made?(routine, songs, false, effects)
                next if %w[rt_music_hold_tune rt_music_release_tune].include?(routine) && !holds

                asm.label("#{routine}_sent")
                asm.la(:t0, routine)
                asm.j("rt_sound_send")
              end
            end

            def emit_send(asm, at)
              asm.label("rt_sound_send")
              asm.lw(:t1, at.call(QUEUED), :gp)
              asm.sltiu(:t2, :t1, MOST_REQUESTS)
              asm.bne(:t2, :zero, "rt_sound_send_room")
              Music.enter(asm, %i[s0 s1 s2])
              asm.move(:s0, :t0)
              asm.move(:s1, :a0)
              asm.move(:s2, :a1)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(LOCK), :gp)
              asm.jal("rt_sound_apply")
              asm.sw(:zero, at.call(LOCK), :gp)
              asm.move(:t0, :s0)
              asm.move(:a0, :s1)
              asm.move(:a1, :s2)
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.lw(:s1, 8, :sp)
              asm.lw(:s2, 12, :sp)
              asm.addiu(:sp, :sp, 16)
              asm.move(:t1, :zero)
              asm.label("rt_sound_send_room")
              asm.sll(:t2, :t1, 3)
              asm.sll(:t3, :t1, 2)
              asm.addu(:t2, :t2, :t3) # REQUEST_BYTES a request
              asm.addu(:t2, :t2, :gp)
              asm.sw(:t0, at.call(QUEUE), :t2)
              asm.sw(:a0, at.call(QUEUE) + 4, :t2)
              asm.sw(:a1, at.call(QUEUE) + 8, :t2)
              asm.addiu(:t1, :t1, 1)
              asm.jr(:ra) { asm.sw(:t1, at.call(QUEUED), :gp) }
            end

            # rt_sound_apply: every request kept, acted on in the order sent, and the music volume
            # taken up.
            def emit_apply(asm, at, level_from)
              asm.label("rt_sound_apply")
              Music.enter(asm, %i[s0 s1])
              asm.move(:s0, :zero)
              asm.label("rt_sound_apply_next")
              asm.lw(:t0, at.call(QUEUED), :gp)
              asm.sll(:t1, :s0, 3)
              asm.sll(:t2, :s0, 2)
              asm.sltu(:t0, :s0, :t0)
              asm.beq(:t0, :zero, "rt_sound_apply_done")
              asm.addu(:t1, :t1, :t2)
              asm.addu(:s1, :t1, :gp)
              asm.lw(:t0, at.call(QUEUE), :s1)
              asm.lw(:a0, at.call(QUEUE) + 4, :s1)
              asm.lw(:a1, at.call(QUEUE) + 8, :s1)
              asm.jalr(:t0)
              asm.addiu(:s0, :s0, 1)
              asm.b("rt_sound_apply_next")
              asm.label("rt_sound_apply_done")
              asm.sw(:zero, at.call(QUEUED), :gp)
              if level_from
                asm.li(:t0, level_from)
                asm.lw(:t0, 0, :t0)
                asm.sw(:t0, at.call(LEVEL), :gp)
              end
              Music.leave(asm, %i[s0 s1])
            end

            # rt_sound_play_here(t0 = a routine, a0 and a1 what it is handed): what was kept
            # applied, and the routine run now, with the interrupt held off the player.
            def emit_play_here(asm, at, songs, effects)
              HERE.each do |routine|
                next unless routine_made?(routine, songs, false, effects)

                asm.label("#{routine}_here")
                asm.la(:t0, routine)
                asm.j("rt_sound_play_here")
              end

              asm.label("rt_sound_play_here")
              Music.enter(asm, %i[s0 s1 s2])
              asm.move(:s0, :t0)
              asm.move(:s1, :a0)
              asm.move(:s2, :a1)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(LOCK), :gp)
              asm.jal("rt_sound_apply")
              asm.move(:a0, :s1)
              asm.move(:a1, :s2)
              asm.jalr(:s0)
              asm.sw(:zero, at.call(LOCK), :gp)
              Music.leave(asm, %i[s0 s1 s2])
            end

            # "<routine>_unbroken": the routine run with the interrupt held off, so a wake cannot
            # come while it is part way through a place or the sound log.
            def emit_unbroken(asm, samples)
              UNBROKEN.each do |routine|
                next unless samples || !routine.start_with?("rt_recordings")

                asm.label("#{routine}_unbroken")
                asm.addiu(:sp, :sp, -4)
                asm.sw(:ra, 0, :sp)
                asm.interrupts_off
                asm.jal(routine)
                asm.interrupts_on
                asm.lw(:ra, 0, :sp)
                asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
              end
            end

            # rt_own_sound(a0 = where its record is in "own_sounds"): the game's own sound on a
            # voice, played (Lowering::Sound#own_sound_record says what a record holds).
            def emit_own_sound(asm, memory, songs)
              asm.label("rt_own_sound")
              Music.enter(asm, %i[s0 s1 s2])
              asm.la(:s0, "own_sounds")
              asm.addu(:s0, :s0, :a0)
              if songs
                stops = { "rt_music_stop_wobble" => Music.wobbles?(memory), "rt_music_stop_shapes" => Music.steps_shapes?(memory),
                          "rt_music_stop_swell" => Music.swells?(memory) }.select { |_, made| made }.keys
                unless stops.empty?
                  asm.lhu(:t0, 2, :s0)
                  asm.beq(:t0, :zero, "rt_own_sound_no_channel")
                  stops.each do |routine|
                    asm.lhu(:a0, 2, :s0)
                    asm.jal(routine)
                  end
                  asm.label("rt_own_sound_no_channel")
                end
              end
              asm.lhu(:s1, 4, :s0)
              asm.addiu(:s2, :s0, 6)
              asm.label("rt_own_sound_next")
              asm.beq(:s1, :zero, "rt_own_sound_log")
              asm.lhu(:t0, 0, :s2)
              asm.lhu(:a0, 2, :s2)
              asm.lh(:a1, 4, :s2)
              Sound::ROUTINES.each do |command, routine|
                asm.li(:t1, command)
                asm.bne(:t0, :t1, "rt_own_sound_not_#{command}")
                asm.jal(routine)
                asm.b("rt_own_sound_made")
                asm.label("rt_own_sound_not_#{command}")
              end
              asm.label("rt_own_sound_made")
              asm.addiu(:s2, :s2, 6)
              asm.addiu(:s1, :s1, -1)
              asm.b("rt_own_sound_next")
              asm.label("rt_own_sound_log")
              asm.lhu(:a0, 0, :s0)
              asm.jal("rt_sound_log")
              Music.leave(asm, %i[s0 s1 s2])
            end

            # rt_sound_wake: one wake, what sound does in one frame (Reference#advance_frame's
            # order).
            def emit_wake(asm, songs, samples)
              asm.label("rt_sound_wake")
              Music.enter(asm)
              asm.jal("rt_recordings_frame") if samples
              asm.jal("rt_music_frame") if songs
              asm.jal("rt_recordings_shapes") if samples # every shape a frame on, after the tune
              asm.jal("rt_sound_fades")
              asm.jal("rt_sound_keys")
              asm.label("rt_sound_wake_done") # the wake is about to return (PS1::SoundClock)
              Music.leave(asm)
            end

            # rt_sound_blank, from the blank's interrupt: a wake for each blank of the pass under
            # way that has had none, unless the game's code has the player or the pass is ending.
            def emit_blank(asm, at)
              asm.label("rt_sound_blank")
              asm.lw(:t0, at.call(STARTED), :gp)
              asm.lw(:t1, at.call(LOCK), :gp)
              asm.lw(:t2, at.call(ENDING), :gp)
              asm.xori(:t0, :t0, 1)
              asm.or(:t0, :t0, :t1)
              asm.or(:t0, :t0, :t2)
              asm.bne(:t0, :zero, "rt_sound_blank_leave")
              Music.enter(asm)
              asm.label("rt_sound_blank_next")
              asm.lw(:t0, at.call(Frame::FRAMES), :gp)
              asm.lw(:t1, at.call(Frame::FRAMES_MARK), :gp)
              asm.lw(:t2, at.call(DONE), :gp)
              asm.subu(:t0, :t0, :t1)
              asm.subu(:t0, :t0, :t2)
              asm.blez(:t0, "rt_sound_blank_done")
              asm.jal("rt_sound_wake")
              asm.lw(:t0, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, at.call(DONE), :gp)
              asm.b("rt_sound_blank_next")
              asm.label("rt_sound_blank_done")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.label("rt_sound_blank_leave")
              asm.jr(:ra)
            end

            # rt_sound_frame, where a pass's wait ends, once the buttons are read: the blanks of the
            # pass the interrupt did not serve, the last of them with what the pass asked for
            # applied first; then, kept for the pass, how many entries the sound log holds, with the
            # pass's number.
            def emit_frame(asm, at, samples, plays_on:)
              wake = -> { asm.jal("rt_sound_wake") }
              asm.label("rt_sound_frame")
              Music.enter(asm)
              asm.label("rt_sound_frame_earlier")
              asm.lw(:t0, at.call(Frame::FRAMES_TAKEN), :gp)
              asm.lw(:t1, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, -1)
              asm.sltu(:t0, :t1, :t0)
              asm.beq(:t0, :zero, "rt_sound_frame_last")
              wake.call
              asm.lw(:t0, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, at.call(DONE), :gp)
              asm.b("rt_sound_frame_earlier")
              asm.label("rt_sound_frame_last")
              asm.jal("rt_sound_apply")
              wake.call
              emit_pass_kept(asm, at, samples, plays_on: plays_on)
              asm.sw(:zero, at.call(DONE), :gp)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(STARTED), :gp)
              asm.sw(:zero, at.call(ENDING), :gp)
              Music.leave(asm)
            end

            # What is kept for the pass whose end is served: how many entries the sound log holds,
            # with the pass's number.
            def emit_pass_kept(asm, at, samples, plays_on:)
              # A game that is over plays on through the same waits and counts no pass, so what was
              # kept for its last pass stands.
              if plays_on
                asm.lw(:t0, at.call(Frame::STATE), :gp)
                asm.bne(:t0, :zero, "rt_pass_kept_stopped")
              end
              asm.jal("rt_recordings_kept_for_pass") if samples
              asm.lw(:t0, at.call(Frame::PASSES), :gp)
              asm.andi(:t1, :t0, Frame::STEPS_KEPT - 1)
              asm.sll(:t1, :t1, 2)
              asm.addu(:t1, :t1, :gp)
              asm.lw(:t2, at.call(Sound::LOGGED), :gp)
              asm.sh(:t2, at.call(Sound::LOGGED_BY_PASS) + 2, :t1)
              asm.sh(:t0, at.call(Sound::LOGGED_BY_PASS), :t1)
              asm.label("rt_pass_kept_stopped") if plays_on # a label costs an instruction here
            end

            # rt_sound_blank for a game on a timer, from the blank's interrupt and the timer's: each
            # blank of the pass that has had no wake, after the timer's wakes of the frames before
            # it, and then the timer's wakes that are due, up to the next blank to be served.
            #
            # That limit holds however the two interrupts arrive. A wake just after a blank is due
            # before the blank's interrupt has been answered: both can be raised by the time either
            # is, and the line timer's is looked at first. Such a wake waits for its blank's.
            def emit_timer_blank(asm, at)
              asm.label("rt_sound_blank")
              asm.lw(:t0, at.call(STARTED), :gp)
              asm.lw(:t1, at.call(LOCK), :gp)
              asm.xori(:t0, :t0, 1)
              asm.or(:t0, :t0, :t1)
              asm.bne(:t0, :zero, "rt_sound_blank_leave")
              Music.enter(asm, %i[s0])
              asm.label("rt_sound_blank_next")
              asm.lw(:t0, at.call(Frame::FRAMES), :gp)
              asm.lw(:t1, at.call(Frame::FRAMES_MARK), :gp)
              asm.lw(:t2, at.call(DONE), :gp)
              asm.subu(:t0, :t0, :t1)
              asm.subu(:t0, :t0, :t2)
              asm.lw(:s0, at.call(DriverTimer::END_FRAME), :gp)
              asm.lw(:t1, at.call(ENDING), :gp)
              asm.addu(:s0, :s0, :t2)
              asm.addiu(:s0, :s0, 1) # the first blank not served
              asm.blez(:t0, "rt_sound_blank_run")
              asm.label("rt_sound_blank_serving") # a blank waits for its wake and the pass is not ending (PS1::SoundClock)
              asm.bne(:t1, :zero, "rt_sound_blank_run") # the game's code serves it
              asm.jal("rt_timer_run") { asm.move(:a0, :s0) }
              emit_wake_on_blank(asm, at)
              asm.jal("rt_sound_wake")
              asm.lw(:t0, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, at.call(DONE), :gp)
              asm.b("rt_sound_blank_next")
              asm.label("rt_sound_blank_run")
              asm.jal("rt_timer_run") { asm.move(:a0, :s0) }
              Music.leave(asm, %i[s0])
              asm.label("rt_sound_blank_leave")
              asm.jr(:ra)
            end

            # The wake exactly on the blank s0 counts to, played ahead of that blank's work, so a
            # note it starts is mixed and takes its shape's first step at that blank
            # (Reference#advance_frame: the wakes through a blank, the mix, then the shapes).
            def emit_wake_on_blank(asm, _at)
              asm.jal("rt_timer_run_on_blank") { asm.move(:a0, :s0) }
            end

            # rt_sound_frame for a game on a timer: as the other, with the timer's wakes of the
            # frames before each blank played ahead of it. What the pass asked for is given its
            # moment, the blank that ended the pass, and the wakes after that blank come once the
            # pass's sound log is kept.
            def emit_timer_frame(asm, at, samples, plays_on:)
              asm.label("rt_sound_frame")
              Music.enter(asm, %i[s0])
              asm.label("rt_sound_frame_earlier")
              asm.lw(:t0, at.call(Frame::FRAMES_TAKEN), :gp)
              asm.lw(:t1, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, -1)
              asm.sltu(:t0, :t1, :t0)
              asm.beq(:t0, :zero, "rt_sound_frame_last")
              asm.lw(:a0, at.call(DriverTimer::END_FRAME), :gp)
              asm.addu(:a0, :a0, :t1)
              asm.jal("rt_timer_run_unbroken") { asm.addiu(:a0, :a0, 1) }
              DriverTimer.emit_interrupts_off(asm)
              asm.lw(:s0, at.call(DriverTimer::END_FRAME), :gp)
              asm.lw(:t0, at.call(DONE), :gp)
              asm.addu(:s0, :s0, :t0)
              asm.addiu(:s0, :s0, 1) # this blank
              emit_wake_on_blank(asm, at)
              asm.jal("rt_sound_wake")
              asm.lw(:t0, at.call(DONE), :gp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, at.call(DONE), :gp)
              DriverTimer.emit_interrupts_on(asm)
              asm.b("rt_sound_frame_earlier")
              asm.label("rt_sound_frame_last")
              asm.lw(:t0, at.call(DriverTimer::ON), :gp)
              asm.bne(:t0, :zero, "rt_sound_frame_going")
              DriverTimer.emit_interrupts_off(asm)
              asm.jal("rt_timer_start")
              DriverTimer.emit_interrupts_on(asm)
              asm.label("rt_sound_frame_going")
              asm.lw(:s0, at.call(DriverTimer::END_FRAME), :gp)
              asm.lw(:t0, at.call(Frame::FRAMES_TAKEN), :gp)
              asm.addu(:s0, :s0, :t0) # the blank that ended the pass
              asm.jal("rt_timer_run_unbroken") { asm.move(:a0, :s0) }
              DriverTimer.emit_interrupts_off(asm)
              asm.sw(:s0, at.call(DriverTimer::END_FRAME), :gp)
              asm.jal("rt_timer_publish")
              # Ahead of the blank's work, and in the pass's sound log: a wake exactly on the blank
              # that ended the pass hears what the pass asked for, as a driver in the blank's
              # interrupt does.
              emit_wake_on_blank(asm, at)
              asm.jal("rt_sound_wake")
              emit_pass_kept(asm, at, samples, plays_on: plays_on)
              asm.jal("rt_timer_song_kept")
              asm.sw(:zero, at.call(DONE), :gp)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(STARTED), :gp)
              asm.sw(:zero, at.call(ENDING), :gp)
              DriverTimer.emit_interrupts_on(asm)
              asm.jal("rt_timer_run_unbroken") { asm.addiu(:a0, :s0, 1) } # up to the next blank
              Music.leave(asm, %i[s0])
            end

            # rt_sound_stopping: the game is stopping. No wake comes from here on; what the stopping
            # pass asked for is applied, which plays its own sounds
            # (Reference::SoundProgram#finish_run), and the voices they start are told to the chip.
            def emit_stopping(asm, at)
              asm.label("rt_sound_stopping")
              Music.enter(asm)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(LOCK), :gp)
              asm.jal("rt_sound_apply")
              asm.jal("rt_sound_keys")
              asm.label("rt_sound_stopping_done") # (PS1::SoundClock)
              Music.leave(asm)
            end
          end
        end
      end
    end
  end
end
