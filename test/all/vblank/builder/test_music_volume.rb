# frozen_string_literal: true

require "test_helper"

# How loud the music plays, moved while it plays.
#
# A part's volume is written into the song. `music_volume` scales every part of whatever song
# is playing, while it plays — a settings screen's music slider, and the level `fade_music_out`
# walks down to silence.
#
# What the Advance's cartridge sets its voices to, and what its speaker plays, is read in the
# emulator in test/lowering/gba/vblank/builder/test_music_volume_cartridge.rb, which plays the
# games kept here in MusicVolumeGames.
module MusicVolumeGames
  include SharedConstants # Builder, which the games below name from inside the module

  # A song holding one long note at volume 12 — on the first square voice, or on whichever voice
  # +plays+ names — and a game that runs +body+ on each pass with the pass number. The game names
  # the song on every pass, or with +named_once+ on its first pass only and then whenever +body+
  # says so.
  # With +shaped_elsewhere+ the game also declares a recording with a shape, which it never plays:
  # a game where any note has a shape mixes every voice by its gain rather than its loudness.
  private def held_note_game(plays: nil, named_once: false, shaped_elsewhere: false, &body)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      # A recording that holds, so a long note does not run out before the test is over.
      instrument :piano, pcm: [60, -60] * 4000, rate: 8000, note: :C4, holds_from: 100 if plays == :piano
      sample :pluck, pcm: [40, -40] * 100, rate: 8000, envelope: { release: 0.1 } if shaped_elsewhere
      song :hold do
        tempo 60
        if plays
          voice(:held, plays: plays) do
            volume 12
            note :C4, :whole
          end
        else
          volume 12
          note :C4, :whole
        end
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :hold if !named_once || pass == 1
        instance_exec(pass, &body)
      end
    end
    b.finalize_program
    b.program
  end

  # The same one held note, named on the first pass, with music fades written as the game's
  # own code:
  # a fade out begun on each pass +fade_outs+ names, for as many frames as it says, and a fade in
  # begun on each pass +fade_ins+ names (no frames: as long as the fade out was).
  private def fading_note_game(fade_outs: {}, fade_ins: {})
    VBlank.game("FADING", consoles: [game_console]) do
      screen :bitmap
      enable_sound
      song :hold do
        tempo 60
        volume 12
        note :C4, :whole
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :hold if pass == 1
        fade_outs.each { |at, frames| fade_music_out frames: frames if pass == at }
        fade_ins.each { |at, frames| fade_music_in frames: frames if pass == at }
      end
    end.program(console: game_console)
  end

  # A drum part: a hit every second, at volume 12.
  private def drum_game(&body)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      song :drums do
        tempo 60
        voice(:kit, plays: :noise) do
          volume 12
          4.times { note :C4, :quarter }
        end
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :drums
        instance_exec(pass, &body)
      end
    end
    b.finalize_program
    b.program
  end
end

class TestMusicVolume < Minitest::Test
  include MusicVolumeGames

  # How loud each voice was set, on the frames it was set, from the interpreter:
  # { frame => [[channel, volume 0..15], ...] }. With +stops+, a frame the music stopped on
  # says :stop_music among them.
  private def loudness_by_frame(program, frames, stops: false)
    i = game_player
    heard = {}
    logged = 0
    i.each_vblank do |frame|
      fresh = i.audio.drop(logged).filter_map do |entry|
        next entry.drop(1) if entry[0] == :loudness

        :stop_music if stops && entry[0] == :stop_music
      end
      logged = i.audio.size
      heard[frame] = fresh unless fresh.empty?
    end
    i.run(program, frames: frames)
    heard
  end

  # A part whose own decay is set rings on its rest as on its notes, so a new volume reaches its voice only at its next
  # note. The voice the other part holds is the one written, and a checked run holds every console to the interpreter.
  def test_a_part_with_a_decay_of_its_own_that_rests_is_not_reached_by_a_new_volume
    why = "songs that fade by a part's own decay through a rest under a music volume"
    %i[native js ruby gbc].each { |run| skip_on_lowering(run, why) }
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:lead) { |v| v.decay :slow and v.rest :quarter and v.note(:C4, :whole, decay: :none) and v.note(:C4, :whole, decay: :none) }
        voice(:second) { |v| v.note :E4, :whole and v.note :E4, :whole }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune
        music_volume 50 if pass == 40
      end
    end
    b.finalize_program

    assert game_player.run(b.program, frames: 45)
  end

  # --- fading the music out and back in ---

  # Said once, it walks the volume down over the frames it was given — the first of them still
  # at full, the last at nothing, the same reckoning `fade_out` makes for the screen — and holds
  # it there. The song goes on playing, silently, until something brings it back.
  def test_a_fade_out_walks_the_music_down_to_silence_and_holds_it_there
    program = fading_note_game(fade_outs: { 10 => 5 })
    heard = loudness_by_frame(program, 30, stops: true).reject { |frame, _| frame == 2 }

    assert_equal [[[1, 9]], [[1, 6]], [[1, 3]], [[1, 0]]], heard.values
    assert_equal (heard.keys.first...heard.keys.first + 4).to_a, heard.keys, "on four frames in a row"
  end

  # Brought in, the music comes up from where it is to full over the frames it was given —
  # after a fade out, from nothing.
  def test_a_fade_in_brings_the_music_up_from_silence
    program = fading_note_game(fade_outs: { 5 => 2 }, fade_ins: { 10 => 5 })
    heard = loudness_by_frame(program, 30).select { |frame, _| frame > 10 }

    assert_equal [[[1, 3]], [[1, 6]], [[1, 9]], [[1, 12]]], heard.values
  end

  # A fade in said while the music is fading out turns the fade round from where it is, rather
  # than dropping to silence first and coming up from there.
  def test_a_fade_in_during_a_fade_out_turns_round_where_it_is
    program = fading_note_game(fade_outs: { 10 => 5 }, fade_ins: { 12 => nil })
    heard = loudness_by_frame(program, 30).reject { |frame, _| frame == 2 }.values.flatten(1)

    refute_includes heard, [1, 0], "it never went silent (#{heard.inspect})"
    assert_equal [1, 12], heard.last, "and came back to full"
  end

  # ...and one said while the music is already at full has nothing to bring up.
  def test_a_fade_in_at_full_volume_changes_nothing
    program = fading_note_game(fade_ins: { 10 => nil })

    assert_equal({ 2 => [[1, 12]] }, loudness_by_frame(program, 30))
  end

  # A fade in said with no length comes up as fast as the last fade out went down.
  def test_a_fade_in_with_no_length_takes_as_long_as_the_fade_out_did
    program = fading_note_game(fade_outs: { 5 => 3 }, fade_ins: { 15 => nil })
    heard = loudness_by_frame(program, 30).select { |frame, _| frame > 15 }

    assert_equal [[[1, 6]], [[1, 12]]], heard.values
  end

  # --- guardrails ---

  private def warnings(&block)
    program = VBlank.game("WARNED", consoles: [game_console], &block).program(console: game_console)
    VBlank::IR::Guardrails::Validator.new.run(program, autofix: false).warnings.map(&:check)
  end

  # A song faded out goes on playing silently, and so does every song after it — the game plays
  # on with no music and nothing says why.
  def test_music_faded_out_and_never_brought_back_is_caught
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      game_loop do
        play_song :tune
        fade_music_out
      end
    end

    assert_includes found, :music_faded_out_never_in
  end

  def test_music_faded_out_and_brought_back_is_not_flagged
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune
        fade_music_out if pass == 10
        fade_music_in if pass == 90
      end
    end

    refute_includes found, :music_faded_out_never_in
  end

  # A fade in down the other branch of a test still brings it back.
  def test_music_brought_back_in_an_else_branch_is_not_flagged
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      over = 0
      game_loop do
        over += 1 if pressed(:a) # a write, so that over is a number the game keeps
        play_song :tune
        if over == 1
          fade_music_out
        else
          fade_music_in
        end
      end
    end

    refute_includes found, :music_faded_out_never_in
  end

  # ...and turning it back up by hand brings it back just as well.
  def test_music_faded_out_and_turned_back_up_is_not_flagged
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune
        fade_music_out if pass == 10
        music_volume 100 if pass == 90
      end
    end

    refute_includes found, :music_faded_out_never_in
  end

  # ...and so does a volume the game works out, the way a settings slider says it.
  def test_music_faded_out_and_turned_up_by_a_slider_is_not_flagged
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      pass = 0
      slider = 80
      game_loop do
        slider += 1 if pressed(:a) # a write, so that slider is a number the game keeps
        pass += 1
        play_song :tune
        fade_music_out if pass == 10
        music_volume slider if pass == 90
      end
    end

    refute_includes found, :music_faded_out_never_in
  end

  def test_a_game_that_never_fades_its_music_is_not_flagged
    found = warnings do
      screen :bitmap
      enable_sound
      song(:tune) { note :C4, :whole }
      game_loop { play_song :tune }
    end

    refute_includes found, :music_faded_out_never_in
  end

  # What lets a game wait for a fade: `music_volume` with no number reads how loud the music is
  # now, 0 to 100. A song switched while nobody can hear it is a song switched without a jump.
  def test_the_music_volume_reads_back_how_loud_the_music_is_now
    program = VBlank.game("LOUD", consoles: [game_console]) do
      screen :bitmap
      enable_sound
      pass = 0
      loud_at_start = 0
      silent_at = 0
      game_loop do
        pass += 1
        loud_at_start = music_volume if pass == 1
        fade_music_out frames: 4 if pass == 2
        silent_at = pass if music_volume == 0 && silent_at == 0
      end
    end.program(console: game_console)
    run = game_player.run(program, frames: 20)

    assert_equal 100, run[:loud_at_start]
    assert_equal 5, run[:silent_at],
                 "a fade runs at the top of a pass, so it is down on passes 3 and 4 and silent by the " \
                 "body of the fifth"
  end

  # A test reads the music's loudness the way the game does, 0 to 100, without the hidden level.
  def test_a_test_reads_the_music_volume_the_game_set
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      pass = 0
      game_loop do
        pass += 1
        music_volume 50 if pass == 2
      end
    end
    b.finalize_program
    quiet = Builder.new
    quiet.instance_eval do
      screen :bitmap
      game_loop {}
    end
    quiet.finalize_program

    assert_equal 50, game_player.run(b.program, frames: 6).music_volume
    assert_equal 100, game_player.run(quiet.program, frames: 2).music_volume, "a game that never set it plays at full"
  end

  # The note starts at its own volume, and a note already sounding drops to half on the frame
  # after the game says so — the same one-frame step `play_song` takes, since the player that
  # sounds the notes reads what the game said at the start of the next frame.
  def test_half_the_music_volume_halves_a_note_already_sounding
    program = held_note_game { |pass| music_volume 50 if pass == 5 }

    assert_equal({ 2 => [[1, 12]], 6 => [[1, 6]] }, loudness_by_frame(program, 10))
  end

  # --- a part on the noise voice ---

  # A drum hit is struck, rings and fades by itself, so there is no held note to set again —
  # striking it again would be a second hit. The level reaches the next hit instead: the first at
  # its own volume, and the second, after the game halves the music, at half.
  def test_half_the_music_volume_reaches_the_next_drum_hit
    program = drum_game { |pass| music_volume 50 if pass == 5 }

    assert_equal({ 2 => [[4, 12]], 62 => [[4, 6]] }, loudness_by_frame(program, 70))
  end

  # --- a part on the wave voice ---

  # The wave voice holds its note at whatever volume it is given, while it plays — so a held
  # note simply gets the new one, and the voice it is on is channel 3.
  def test_half_the_music_volume_halves_a_note_on_the_wave_voice
    program = held_note_game(plays: :triangle) { |pass| music_volume 50 if pass == 5 }

    assert_equal({ 2 => [[3, 12]], 6 => [[3, 6]] }, loudness_by_frame(program, 10))
  end
end
