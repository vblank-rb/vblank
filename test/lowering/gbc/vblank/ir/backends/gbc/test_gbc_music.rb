# frozen_string_literal: true

require "test_helper"
require "stringio"

# A color game's songs in the cartridge's banks (GBC::Music). The part of a Color cartridge that is
# always in view holds 16384 bytes, the framework's own code among them, and every song is kept
# there while they fit. A game with more music than that has its songs' notes kept in the banks
# instead, and the player puts a song's bank in view as it reads it. The run checks the cartridge
# against the interpreter after every pass, the sound log among what it compares.
class TestGBCMusic < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # A note's pitch a sixteenth long, then the next: a tune that never repeats a bar.
  PITCHES = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5 F5 G5].freeze

  # Notes enough in each part that one part fills most of a bank: every part's notes start a bank
  # of their own, so two songs' notes are at one address in two banks.
  LONG = 1800

  # +songs+ songs of +notes+ sixteenths on two square voices, then +game+ — the game loop, handed
  # the frame count — after them.
  private def long_songs(songs: 3, notes: LONG, &game)
    pitches = PITCHES
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      enable_sound
      songs.times do |s|
        song :"tune#{s}" do
          tempo 240
          voice(:lead) { |v| notes.times { |n| v.note pitches[(n + s) % pitches.length], :sixteenth } }
          voice(:harmony) { |v| notes.times { |n| v.note pitches[(n * 5) % pitches.length], :sixteenth } }
        end
      end
      tick = var :tick, 0
      instance_exec(tick, &game)
    end
    b.finalize_program
    b.program
  end

  # Where each song's lead notes went in the cartridge: [bank, address], by song number.
  private def lead_notes_placed(program, songs)
    code = GBC.new.build(program).built.code
    (0...songs).map { |s| code.fetch("music_notes_#{s}_0_first").then { |place| [place.bank, place.address] } }
  end

  private def voice_entries(program, frames) = game_player.run(program, frames: frames).audio.count { |entry| entry.first == :voice }

  # Two parts of a sixteenth a note at this tempo start ten notes each in forty frames, the second
  # song's and then the third's, which each start a bank.
  def test_songs_bigger_than_the_part_always_in_view_play_as_the_interpreter_plays_them
    program = long_songs do |tick|
      play_song :tune1
      game_loop do
        tick.increase! 1
        play_song :tune2 if tick == 20
      end
    end
    placed = lead_notes_placed(program, 3)

    assert placed.all? { |bank, _| bank.positive? }, "every song's notes in a bank"
    assert_equal placed[1].last, placed[2].last, "the two songs' notes at one address, in two banks"
    assert_operator voice_entries(program, 40), :>=, 18
  end

  # A song that comes round, kept in a bank beside long ones: its notes are read again from its
  # bank once it has played to its end.
  def test_a_song_kept_in_a_bank_comes_round
    program = long_songs do |tick|
      song :short do
        tempo 240
        voice(:lead) { |v| PITCHES.first(4).each { |pitch| v.note pitch, :sixteenth } }
      end
      play_song :short
      game_loop { tick.increase! 1 }
    end

    assert_operator voice_entries(program, 40), :>=, 9
  end

  # A tune started where it is named (`this_frame: true`) takes its first frame there, its bank put
  # in view outside the frame's interrupt.
  def test_a_song_kept_in_a_bank_starts_on_the_frame_it_is_named
    program = long_songs do |tick|
      game_loop do
        tick.increase! 1
        play_song :tune1, this_frame: true if tick == 5
      end
    end

    assert_operator voice_entries(program, 20), :>=, 8
  end

  # A sound effect over a song kept in a bank: its notes stay in the part always in view, and it
  # takes its voice from the song and gives it back.
  def test_a_sound_effect_plays_over_a_song_kept_in_a_bank
    score = VBlank::Audio::Score
    zap = score.new(tempo: 120, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :E5, length: 12)])])
    program = long_songs do |tick|
      sfx = sound_effects :sfx, { zap: zap }
      play_song :tune0
      game_loop do
        tick.increase! 1
        sfx.play :zap if tick == 10
      end
    end

    assert_operator voice_entries(program, 30), :>=, 12
  end

  # +count+ short effects, each two notes of its own and all different, kept in a list the game
  # plays from by number. The first +grouped+ are one group, so a later one cuts an earlier one off.
  # +priorities+ gives effects a priority by name, every other's 0, so one of lower priority is not
  # played over one of its group sounding.
  private def many_effects(count, grouped: 4, priorities: {})
    score = VBlank::Audio::Score
    (0...count).to_h do |n|
      notes = [score::Note.new(at: 0, key: PITCHES[n % PITCHES.length], length: 3 + (n % 5)),
               score::Note.new(at: 8, key: PITCHES[(n * 5) % PITCHES.length], length: 3)]
      [:"zap#{n}", score.new(tempo: 120, group: (:first_ones if n < grouped), priority: priorities.fetch(:"zap#{n}", 0),
                             parts: [score::Part.new(notes: notes)])]
    end
  end

  private def many_effects_game(count, song: false, grouped: 4, priorities: {}, &loop_body)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    pitches = PITCHES
    effects = many_effects(count, grouped: grouped, priorities: priorities)
    b.instance_eval do
      enable_sound
      sfx = sound_effects :sfx, effects
      if song
        song(:tune) { tempo(240) && voice(:lead) { |v| 16.times { |n| v.note pitches[n % 12], :sixteenth } } }
        play_song :tune
      end
      tick = var :tick, 0
      game_loop do
        tick.increase! 1
        instance_exec(sfx, tick, &loop_body)
      end
    end
    b.finalize_program
    b.program
  end

  # Sound effects by the dozen. Each effect written out in the part always in view takes more than
  # its notes, so a game with many cannot fit. One that does not fit otherwise keeps every effect
  # in the banks with one player, and they sound as the interpreter says.
  def test_many_sound_effects_build_and_play_as_the_interpreter_plays_them
    program = many_effects_game(60) do |sfx, tick|
      sfx.play :zap3 if tick == 2
      sfx.play :zap41 if tick == 3
      sfx.play :zap59 if tick == 30
    end

    assert_operator voice_entries(program, 45), :>=, 4
  end

  def test_many_sound_effects_beside_a_song_take_its_voice_and_give_it_back
    program = many_effects_game(60, song: true) do |sfx, tick|
      sfx.play :zap7 if tick == 6
    end

    assert_operator voice_entries(program, 40), :>=, 8
  end

  def test_sound_effects_kept_in_the_banks_leave_the_part_always_in_view_alone
    code = GBC.new.build(many_effects_game(60) { |sfx, tick| sfx.play :zap3 if tick == 2 }).built.code

    assert_operator code.fetch("sfx_notes_0_0").bank, :>, 0
    refute code.key?("rt_sfx_frame_0"), "one player for every effect, not a player each"
  end

  # Effects asked for in any order still play highest rank first, since whoever writes a voice first
  # on a frame keeps it.
  def test_sound_effects_asked_for_out_of_rank_order_play_highest_rank_first
    program = many_effects_game(60) do |sfx, tick|
      if tick == 2
        sfx.play :zap30
        sfx.play :zap59
        sfx.play :zap41
        sfx.play :zap5
      end
    end

    assert_operator voice_entries(program, 30), :>=, 4
  end

  # An effect asked for twice before it starts plays once.
  def test_a_sound_effect_asked_for_twice_on_a_pass_plays_once
    program = many_effects_game(60) do |sfx, tick|
      if tick == 2
        sfx.play :zap9
        sfx.play :zap9
      end
    end

    assert_operator voice_entries(program, 30), :>=, 2
  end

  # Cut off by the next of its group where that is asked for, an effect is over at once, and it can
  # be asked for again on the same pass and play from its start, once.
  def test_a_sound_effect_cut_off_on_a_pass_can_be_asked_for_again_on_that_pass
    program = many_effects_game(60) do |sfx, tick|
      sfx.play :zap0 if tick == 2
      if tick == 6
        sfx.play :zap1, this_frame: true
        sfx.play :zap0, this_frame: true
      end
    end

    assert_operator voice_entries(program, 30), :>=, 4
  end

  # Many effects in one group, of three priorities, decide as the interpreter does: one of lower
  # priority is not played over the one of its group sounding, one of the same or higher cuts it
  # off, one asked for after the last has ended starts, and effects asked for on one pass to start
  # where they are asked for decide in turn. The run checks every pass.
  def test_many_effects_in_one_group_decide_as_the_interpreter_does
    priorities = { zap41: 2, zap10: 1, zap50: 2, zap22: 1, zap23: 2 }
    program = many_effects_game(60, grouped: 60, priorities: priorities) do |sfx, tick|
      sfx.play :zap41 if tick == 2
      sfx.play :zap10 if tick == 4 # lower: not played over zap41
      sfx.play :zap50 if tick == 6 # the same: cuts zap41 off
      sfx.play :zap57 if tick == 40 # zap50 has ended: starts
      if tick == 44
        sfx.play :zap22, this_frame: true # higher: cuts zap57 off
        sfx.play :zap57, this_frame: true # lower: not played over zap22
        sfx.play :zap23, this_frame: true # higher: cuts zap22 off
      end
      sfx.play :zap22 if tick == 46 # lower: not played over zap23
    end

    assert_operator voice_entries(program, 80), :>=, 8
  end

  # An effect played to its end is asleep again, and can start again.
  def test_a_sound_effect_played_to_its_end_plays_again
    program = many_effects_game(60) do |sfx, tick|
      sfx.play :zap9 if tick == 2
      sfx.play :zap9 if tick == 60
    end

    assert_operator voice_entries(program, 80), :>=, 4
  end

  # What the player's routines took of each frame, with +count+ effects in the banks, the first
  # +grouped+ of them one group. The game plays +effect+ on every pass whose number, masked by +mask+,
  # is 1, or once at pass 100000 where +mask+ is 0.
  private def share_of_frame_in_effect_player(count, effect:, mask: 0, grouped: 4)
    effects = many_effects(count, grouped: grouped)
    game = VBlank.game("EFFECTS #{count}", consoles: %i[gbc]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      tick = var :tick, 0
      game_loop do
        tick.increase! 1
        if mask.zero?
          sfx.play effect if tick == 100_000
        elsif (tick & mask) == 1
          sfx.play effect
        end
      end
    end
    result = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
                 .profile(out: StringIO.new, frames: 30)
    result.runtime.select { |spent| spent.routine.start_with?("rt_sfx") }.sum(&:share)
  end

  # Quiet effects cost a frame almost nothing, however many a game has.
  def test_quiet_sound_effects_cost_a_frame_almost_nothing
    share = share_of_frame_in_effect_player(120, effect: :zap9)

    assert_operator share, :<, 0.002
  end

  # One effect sounding costs the same in a game of twice as many: the player visits only what is
  # awake.
  def test_one_sound_effect_sounding_costs_the_same_with_more_effects_asleep
    few = share_of_frame_in_effect_player(60, effect: :zap9, mask: 7)
    many = share_of_frame_in_effect_player(120, effect: :zap9, mask: 7)

    assert_operator few, :>, 0
    assert_operator many, :<, few * 1.25
  end

  # Starting an effect of a group costs the same in a game of twice as many effects in that group:
  # the one of its group sounding is found among what is awake, not by looking at every effect. The
  # effect started is the group's last, every sixteen passes, so the one before has ended and none
  # of the group is sounding.
  def test_starting_a_grouped_sound_effect_costs_the_same_with_more_effects_in_its_group
    few = share_of_frame_in_effect_player(60, grouped: 60, effect: :zap59, mask: 15)
    many = share_of_frame_in_effect_player(120, grouped: 120, effect: :zap119, mask: 15)

    assert_operator few, :>, 0
    assert_operator many, :<, few * 1.25
  end
end
