# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A sound's name the game picks as it plays (`beep(up ? :a : :b)`, or `tone` after it was set to
# one) and hands to a sound verb. It sounds what the same game sounds with an `if` that writes
# each name out, which is the answer key of every case here.
class TestSoundPickedByAName < Minitest::Test
  include RubyAnswers

  # The passes each pair of games is heard over: long enough that every name is picked.
  PASSES = 24

  Bat = Struct.new(:cry)

  # A part that leaves before its sound where it holds no name of one.
  class Bell
    def initialize(game)
      @game = game
      @tone = :high
    end

    def hush = @tone = :none

    def ring
      return if @tone == :none

      @game.beep(@tone)
    end
  end

  # A part that keeps Arrays of bytes, and gives the name of one a number.
  class Thinker
    def initialize
      @ply = 0
      @movers = Array.new(4, 0, width: :byte)
      @other = Array.new(4, 1, width: :byte)
    end

    def step
      @ply = 1 - @ply
      @movers = 0 if @ply == 2
      @movers = @other if @ply == 1
      @movers[0]
    end
  end

  private def assert_sounds_alike(picked, written)
    heard = sounds_of(written)

    assert_operator heard.uniq.size, :>, 1, "the written game makes more than one sound"
    assert_equal heard, sounds_of(picked)
  end

  private def sounds_of(game)
    player = game_player
    player.run(built_program(:compiled, &game), frames: PASSES)
    player.audio.dup
  end

  # A game that makes its sounds in +line+, run each pass but the last few: the PlayStation
  # holds a pass's sound to the pass's end, so a run ends on passes that make none. `n` counts
  # the passes and `up` is true two passes in four.
  private def sounding(line)
    proc do
      screen :bitmap
      define_sound :a, frequency: 440
      define_sound :b, frequency: 880
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        instance_exec(n, up, &line) if n < 20
      end
    end
  end

  def test_a_name_picked_by_a_ternary
    assert_sounds_alike(sounding(proc { |_n, up| beep(up ? :a : :b) }),
                        sounding(proc { |_n, up| if up then beep(:a) else beep(:b) end }))
  end

  def test_a_name_kept_in_a_local
    picked = sounding(proc do |n, up|
      tone = up ? :a : :b
      tone = :high if n % 5 == 0
      beep(tone)
    end)
    written = sounding(proc do |n, up|
      if n % 5 == 0 then beep(:high)
      elsif up then beep(:a)
      else beep(:b)
      end
    end)

    assert_sounds_alike(picked, written)
  end

  def test_a_name_kept_in_an_instance_variable_and_set_below_the_line_that_plays_it
    picked = proc do
      screen :bitmap
      define_sound :a, frequency: 440
      @tone = :a
      n = 0
      game_loop do
        n += 1
        beep(@tone) if n < 20
        @tone = :low if n > 3
        @tone = :blip if n > 6
      end
    end
    written = proc do
      screen :bitmap
      define_sound :a, frequency: 440
      n = 0
      game_loop do
        n += 1
        next if n >= 20

        if n > 7 then beep(:blip)
        elsif n > 4 then beep(:low)
        else beep(:a)
        end
      end
    end

    assert_sounds_alike(picked, written)
  end

  def test_a_name_picked_from_an_array_or_a_hash
    written = sounding(proc { |_n, up| if up then beep(:a) else beep(:b) end })

    assert_sounds_alike(sounding(proc { |_n, up| beep(%i[b a][up ? 1 : 0]) }), written)
    assert_sounds_alike(sounding(proc { |_n, up| beep({ x: :a, y: :b }[up ? :x : :y]) }), written)
  end

  def test_the_shape_of_a_beep_picked_by_name
    assert_sounds_alike(sounding(proc { |_n, up| beep(:a, duty: up ? :half : :quarter, decay: up ? :slow : :fast) }),
                        sounding(proc { |_n, up| if up then beep(:a, duty: :half, decay: :slow) else beep(:a, duty: :quarter, decay: :fast) end }))
  end

  def test_a_name_and_a_shape_both_picked
    picked = sounding(proc { |n, up| beep(up ? :a : :b, duty: n % 3 == 0 ? :half : :eighth) })
    written = sounding(proc do |n, up|
      if n % 3 == 0
        if up then beep(:a, duty: :half) else beep(:b, duty: :half) end
      elsif up then beep(:a, duty: :eighth)
      else beep(:b, duty: :eighth)
      end
    end)

    assert_sounds_alike(picked, written)
  end

  def test_a_noise_picked_by_name
    assert_sounds_alike(sounding(proc { |_n, up| noise(up ? :kick : :hat) }),
                        sounding(proc { |_n, up| if up then noise(:kick) else noise(:hat) end }))
    assert_sounds_alike(sounding(proc { |_n, up| noise(pitch: up ? :low : :high, decay: up ? :slow : :fast) }),
                        sounding(proc { |_n, up| if up then noise(pitch: :low, decay: :slow) else noise(pitch: :high, decay: :fast) end }))
  end

  # `noise nil` is the plain hit, as `noise` with no name is.
  def test_a_noise_picked_as_a_name_or_nil
    assert_sounds_alike(sounding(proc { |_n, up| noise(up ? :kick : nil) }),
                        sounding(proc { |_n, up| if up then noise(:kick) else noise end }))
  end

  def test_a_wave_and_its_note_picked_by_name
    assert_sounds_alike(sounding(proc { |_n, up| wave(up ? :sine : :square, up ? :C4 : :E4) }),
                        sounding(proc { |_n, up| if up then wave(:sine, :C4) else wave(:square, :E4) end }))
    assert_sounds_alike(sounding(proc { |_n, up| wave(:triangle, :C4, volume: up ? :half : :full) }),
                        sounding(proc { |_n, up| if up then wave(:triangle, :C4, volume: :half) else wave(:triangle, :C4) end }))
  end

  def test_a_song_picked_by_name
    songs = proc do
      screen :bitmap
      song(:calm) { note :C4, :whole }
      song(:storm) { note :G4, :whole }
    end
    picked = proc do
      instance_exec(&songs)
      n = 0
      game_loop do
        n += 1
        play_song(n % 8 < 4 ? :calm : :storm)
      end
    end
    written = proc do
      instance_exec(&songs)
      n = 0
      game_loop do
        n += 1
        if n % 8 < 4 then play_song :calm else play_song :storm end
      end
    end

    assert_sounds_alike(picked, written)
  end

  def test_an_effect_of_a_list_picked_by_name
    score = lambda do |key|
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: key)])
      VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2)
    end
    effects = { hit: score.call(:C5), spark: score.call(:G5) }
    listed = lambda do |line|
      proc do
        screen :bitmap
        sfx = sound_effects :sfx, effects
        n = 0
        game_loop do
          n += 1
          instance_exec(sfx, n, &line)
        end
      end
    end

    assert_sounds_alike(listed.call(proc { |sfx, n| sfx.play(n % 8 < 4 ? :hit : :spark) if n % 4 == 0 }),
                        listed.call(proc { |sfx, n| if n % 8 < 4 then (sfx.play(:hit) if n % 4 == 0) elsif n % 4 == 0 then sfx.play(:spark) end }))
  end

  def test_a_song_of_a_list_picked_by_name
    score = lambda do |key|
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: key)])
      VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2)
    end
    tunes = { calm: score.call(:C5), storm: score.call(:G5) }
    listed = lambda do |line|
      proc do
        screen :bitmap
        music = songs :tunes, tunes
        n = 0
        game_loop do
          n += 1
          instance_exec(music, n, &line)
        end
      end
    end

    assert_sounds_alike(listed.call(proc { |music, n| music.play(n % 8 < 4 ? :calm : :storm) }),
                        listed.call(proc { |music, n| if n % 8 < 4 then music.play(:calm) else music.play(:storm) end }))
  end

  def test_an_effect_of_a_list_whose_entries_are_in_another_order_than_the_names
    score = lambda do |key|
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: key)])
      VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2)
    end
    effects = { zap: score.call(:A5), hit: score.call(:C5), spark: score.call(:G5) }
    listed = lambda do |line|
      proc do
        screen :bitmap
        sfx = sound_effects :sfx, effects
        n = 0
        game_loop do
          n += 1
          instance_exec(sfx, n, &line)
        end
      end
    end

    assert_sounds_alike(listed.call(proc { |sfx, n| sfx.play(%i[spark zap hit][n / 4 % 3], now: true) if n % 4 == 0 && n < 20 }),
                        listed.call(proc do |sfx, n|
                          if n % 4 == 0 && n < 20
                            case n / 4 % 3
                            when 0 then sfx.play(:spark, now: true)
                            when 1 then sfx.play(:zap, now: true)
                            else sfx.play(:hit, now: true)
                            end
                          end
                        end))
  end

  # A name that stands for "no sound", tested before the line plays it.
  def test_a_name_that_is_no_sound_is_left_out_by_the_games_own_test
    picked = sounding(proc do |n, up|
      tone = :none
      tone = :a if up
      tone = :b if n % 5 == 0
      beep(tone) if tone != :none
    end)
    written = sounding(proc do |n, up|
      if n % 5 == 0 then beep(:b)
      elsif up then beep(:a)
      end
    end)

    assert_sounds_alike(picked, written)
  end

  # The test round the call keeps :none from the sound, in the func it calls.
  def test_a_name_that_is_no_sound_is_left_out_by_a_test_round_the_call
    picked = proc do
      screen :bitmap
      define_sound :a, frequency: 440
      define_sound :b, frequency: 880
      n = 0
      tone = :none
      func(:play_it) { beep tone }
      game_loop do
        n += 1
        tone = :a
        tone = :b if n % 4 < 2
        tone = :none if n % 5 == 0
        call :play_it if n < 20 && tone != :none
      end
    end
    written = proc do
      screen :bitmap
      define_sound :a, frequency: 440
      define_sound :b, frequency: 880
      n = 0
      game_loop do
        n += 1
        if n < 20 && n % 5 != 0
          if n % 4 < 2 then beep(:b)
          else beep(:a)
          end
        end
      end
    end

    assert_sounds_alike(picked, written)
  end

  def test_a_name_a_test_round_every_call_keeps_from_the_line_is_not_warned_of
    assert_equal [], names_warned_of {
      screen :bitmap
      n = 0
      t = :high
      func(:play_it) { beep t }
      func(:play_later) { call :play_it }
      game_loop do
        n += 1
        t = :none if n > 3
        call :play_it if t != :none
        call :play_later if t != :none
      end
    }
  end

  def test_a_name_one_call_lets_through_is_warned_of
    assert_equal [":none"], names_warned_of {
      screen :bitmap
      n = 0
      t = :high
      func(:play_it) { beep t }
      game_loop do
        n += 1
        t = :none if n > 3
        call :play_it if t != :none
        call :play_it if n > 0
      end
    }
  end

  # A name kept in a field of a thing in an Array, which the build cannot follow from line to
  # line: it can be any the game names.
  def test_a_name_kept_in_a_field_of_a_thing_in_an_array
    picked = proc do
      screen :bitmap
      bats = [Bat.new(:high), Bat.new(:low)]
      n = 0
      game_loop do
        n += 1
        bats.each { |bat| bat.cry = :blip if n > 3 && bat.cry == :high }
        bats.each { |bat| beep(bat.cry) } if n < 20
      end
    end
    written = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        next if n >= 20

        if n > 3 then beep(:blip) else beep(:high) end
        beep(:low)
      end
    end

    assert_sounds_alike(picked, written)
  end

  def test_a_name_picked_in_a_scene_and_given_a_name_a_later_scene_writes
    scenes = lambda do |line|
      proc do
        screen :bitmap
        mood = :first
        tone = :high
        scene :first do
          instance_exec(tone, &line)
          mood = :second
        end
        scene :second do
          instance_exec(tone, &line)
          tone = :low
          mood = :first
        end
        n = 0
        game_loop do
          n += 1
          call mood if n < 20
        end
      end
    end
    written = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        if n < 3 then beep(:high) elsif n < 20 then beep(:low) end
      end
    end

    assert_sounds_alike(scenes.call(proc { |tone| beep(tone) }), written)
  end

  # `roll` writes the number it is handed the name of, above the loop and in it, and that number
  # picks the sound.
  def test_a_name_picked_by_a_rolled_number
    picked = proc do
      screen :bitmap
      cries = %i[high low blip]
      first = 0
      pick = 0
      roll :first, 0..2
      n = 0
      game_loop do
        n += 1
        roll :pick, 0..2
        beep(cries[n < 3 ? first : pick]) if n < 20
      end
    end
    written = proc do
      screen :bitmap
      first = rand(0..2)
      n = 0
      game_loop do
        n += 1
        pick = rand(0..2)
        next if n >= 20

        which = n < 3 ? first : pick
        if which == 0 then beep(:high)
        elsif which == 1 then beep(:low)
        else beep(:blip)
        end
      end
    end

    assert_sounds_alike(picked, written)
  end

  # A build with sound left out builds every sound verb as nothing, a picked name's too.
  def test_a_picked_name_builds_with_sound_left_out
    game = VBlank.game("HUSHPICK", consoles: %i[gba]) do
      screen :bitmap
      song(:calm) { note :C4, :whole }
      song(:storm) { note :G4, :whole }
      sfx = sound_effects :sfx, {}
      n = 0
      game_loop do
        n += 1
        tone = n.even? ? :calm : :storm
        beep(n.even? ? :high : :low)
        play_song tone
        noise(n.even? ? :kick : :hat)
        sfx.play(tone) if n > 100
      end
    end
    player = VBlank::IR::Backends::Reference.new
    player.run(game.slice(:silent).program(console: :gba), frames: PASSES)

    assert_empty player.audio
  end

  def test_a_game_that_plays_a_name_that_is_no_sound_stops
    stops("beep of :none", /:none, which is no sound/) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        tone = n > 1 ? :none : :high
        beep(tone) if n > 0
      end
    end
  end

  # The names each line of +game+ is warned of.
  private def names_warned_of(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.select { |each| each.check == VBlank::IR::Guardrails::Checks::NameNoVerbTakes::NAME }
            .map { |each| each.message[/can be given `?(.*?)`?, which/, 1] }
  end

  private def warned(named, line)
    assert_equal named, names_warned_of(&sounding(line))
  end

  def test_a_name_that_is_no_sound_is_warned_of_at_its_line
    message = nil
    game = sounding(proc { |n, up| beep(up ? :high : :boop) if n > 1 })
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks).warnings.each { |each| message = each.message }

    assert_match(/`beep` can be given `:boop`, which is no sound.*the game stops.*:high/, message)
    assert_match(/beep\(up \? :high : :boop\)/, File.readlines(__FILE__)[message[/\.rb:(\d+)/, 1].to_i - 1])
  end

  def test_each_way_to_hold_a_name_that_is_no_sound_is_warned_of
    warned ["nil"], proc { |n, up| beep(up ? :high : nil) if n > 1 }
    warned ["nil"], proc { |_n, up| beep(up ? :high : nil) }
    warned [":boop"], proc { |n, _up| beep(%i[high boop][n % 2]) }
    warned [":boop"], proc { |n, up|
      tone = up ? :high : :low
      tone = :boop if n == 3
      beep(tone) if n > 0
    }
    warned [":thin"], proc { |n, up| beep(:a, duty: up ? :half : :thin) if n > 0 }
    warned [":bang"], proc { |n, up| noise(up ? :kick : :bang) if n > 0 }
  end

  def test_a_name_in_a_list_that_has_no_entry_of_it_is_warned_of
    messages = names_warned_of do
      screen :bitmap
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])
      music = songs :tunes, { calm: VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2) }
      n = 0
      game_loop do
        n += 1
        music.play(n.even? ? :calm : :storm) if n > 1
      end
    end

    assert_equal [":storm"], messages
  end

  # A test of the game's that keeps the name from the line: around it, or a jump above it.
  def test_a_name_the_games_own_test_keeps_from_the_line_is_not_warned_of
    tone = lambda do |line|
      proc do |n, up|
        t = :high
        t = :none if n > 3
        instance_exec(t, n, up, &line)
      end
    end

    warned [], tone.call(proc { |t, _n, _up| beep(t) unless t == :none })
    warned [], tone.call(proc { |t, _n, _up| beep(t) if t != :none })
    warned [], tone.call(proc { |t, n, _up| beep(t) if t != :none && n > 1 })
    warned [], tone.call(proc { |t, _n, _up| beep(t) if t == :high || t == :low })
    warned [], tone.call(proc { |t, _n, _up| if t == :none then pixel(1, 1, :white) else beep(t) end })
    warned [], tone.call(proc { |t, _n, _up| case t when :none then pixel(1, 1, :white) else beep(t) end })
    warned [], tone.call(proc { |t, n, _up| (beep(t) if n > 1) unless t == :none })
    warned [], tone.call(proc { |t, _n, _up| 2.times { next if t == :none; beep(t) } })
    warned [], tone.call(proc { |t, _n, _up| 2.times { break if t == :none; beep(t) } })
    warned [], proc { |_n, up| s = (up ? :high : nil); beep(s) if s }
    warned [], proc { |_n, up| s = (up ? :high : nil); beep(s) unless s.nil? }
    warned [":none"], tone.call(proc { |t, n, _up| beep(t) if n > 0 })
    warned [":none"], tone.call(proc { |t, _n, _up| beep(t) if t == :none })
    warned [":none"], tone.call(proc { |t, n, _up| pixel(1, 1, :white) if t == :none; beep(t) if n > 0 })
  end

  # More tests that keep a name out: a loop's own condition, a list of names, a ternary and a
  # lambda that returns.
  def test_a_loop_condition_or_a_list_of_names_keeps_a_name_from_the_line
    tone = lambda do |line|
      proc do |n, up|
        t = :high
        t = :none if n > 3
        instance_exec(t, n, up, &line)
      end
    end

    warned [], tone.call(proc { |t, _n, _up| k = 0; while k < 1 && t != :none; beep(t); k += 1; end })
    warned [], tone.call(proc { |t, _n, _up| k = 0; until t == :none || k == 1; beep(t); k += 1; end })
    warned [], tone.call(proc { |t, _n, _up| beep(t) if %i[high low].include?(t) })
    warned [], tone.call(proc { |t, _n, _up| t == :none ? 0 : beep(t) })
    warned [], tone.call(proc { |t, _n, _up| say = ->(k) { return if k == :none; beep(k) }; say.call(t) })
    warned [], proc { |n, _up| t = %i[high none low][n % 3]; next if t == :none || t == :low; beep(t) }
  end

  # A test proves nothing once the value is set between it and the line, and a jump proves
  # nothing unless it always runs and leaves a loop the line is in.
  def test_a_test_that_does_not_keep_a_name_from_the_line_does_not_quiet_its_warning
    cue = lambda do |line|
      proc do |n, up|
        t = up ? :high : :boop
        instance_exec(t, n, &line)
      end
    end

    warned [":boop"], cue.call(proc { |t, n| if t == :high; t = :boop if n > 100; beep(t); end })
    warned [":boop"], cue.call(proc { |t, n| next if t == :boop; t = :boop if n > 100; beep(t) })
    warned [":boop"], cue.call(proc { |t, n| 3.times { |i| break if i == n } if t == :boop; beep(t) if n > 0 })
    warned [":boop"], cue.call(proc { |t, n| if t == :boop; next if n > 3; end; beep(t) if n > 0 })
    warned [":boop"], cue.call(proc { |t, n| beep(t) if t == :high || n > 1 })
    warned [":boop"], cue.call(proc { |t, n| other = n > 1 ? :high : :low; beep(t) if other != :boop })
  end

  # A line that sets one name for sure is the only name that gets there.
  def test_the_name_warned_of_is_the_one_that_can_get_to_the_line
    warned [":hti"], proc { |n, _up|
      cue = :none
      cue = :low if n > 100
      if cue == :none
        cue = :hti
        beep(cue)
      end
    }
    warned [":hti"], proc { |n, up|
      cue = :high
      next if cue == :hti

      cue = up ? :low : :hti
      beep(cue) if n > 0
    }
  end

  def test_a_name_set_by_a_func_called_between_the_test_and_the_line_is_warned_of
    assert_equal [":none"], (names_warned_of do
      screen :bitmap
      define_sound :a, frequency: 440
      tone = :a
      func(:spoil) { tone = :none }
      n = 0
      game_loop do
        n += 1
        next if tone == :none

        call :spoil if n > 3
        beep(tone)
      end
    end)
  end

  def test_a_list_given_only_names_it_has_no_entry_of_is_refused
    refused("play of two names no entry has", /give it the name of an entry of the list/, on: :compiled) do
      screen :bitmap
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])
      sfx = sound_effects :sfx, { calm: VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2) }
      n = 0
      game_loop do
        n += 1
        sfx.play(n.even? ? :hti : :zpa) if n > 1
      end
    end
  end

  def test_a_name_left_out_by_a_return_or_by_a_test_of_a_field_is_not_warned_of
    returned = names_warned_of do
      screen :bitmap
      bell = Bell.new(self)
      n = 0
      game_loop do
        n += 1
        bell.hush if n > 3
        bell.ring
      end
    end
    field = names_warned_of do
      screen :bitmap
      bats = [Bat.new(:high), Bat.new(:low)]
      n = 0
      game_loop do
        n += 1
        bats.each { |bat| bat.cry = :none if n > 3 }
        bats.each { |bat| beep(bat.cry) unless bat.cry == :none }
      end
    end

    assert_empty returned
    assert_empty field
  end

  # One thing of an Array holds no name of a sound, and a test keeps it from the line.
  def test_a_field_that_only_holds_the_tested_name_is_built
    assert_empty(names_warned_of do
      screen :bitmap
      bats = [Bat.new(:high), Bat.new(:none)]
      game_loop do
        bats.each { |bat| bat.cry = :none if pressed(:b) }
        bats.each { |bat| beep(bat.cry) unless bat.cry == :none }
      end
    end)
  end

  def test_a_picked_song_with_no_song_is_refused
    refused("play_song of a picked name, no song", /`play_song` is given a name.*has no song/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        play_song(n.even? ? :calm : :storm)
      end
    end
  end

  def test_a_game_that_plays_nil_stops
    stops("beep of an Array read past the end", /nil, which is no sound/) do
      screen :bitmap
      i = 0
      game_loop do
        i += 1
        beep(%i[high low][i])
      end
    end
  end

  def test_a_name_that_is_no_sound_on_a_line_that_always_plays_is_refused
    refused("beep(up ? :high : :boop)", /:boop, which is no sound/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        beep(n.even? ? :high : :boop)
      end
    end
  end

  def test_a_pick_with_no_name_of_a_sound_is_refused
    refused("noise of two names of no noise", /which is no noise sound/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        noise(n.even? ? :bang : :crash) if n > 2
      end
    end
  end

  def test_a_name_or_a_number_is_refused_with_the_way_to_write_it
    refused("beep(up ? :high : 440)", /a name or a number.*one `beep` in each/m, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        beep(n.even? ? :high : 440)
      end
    end
  end

  # A pitch is a whole number, so one that may hold a fraction is refused in the words a written
  # fraction is.
  def test_a_pitch_that_may_hold_a_fraction_is_refused_as_a_written_fraction_is
    words = /`beep` needs a pitch that is a whole number of hertz above 0/
    refused("beep(up ? 440.5 : 880)", words, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        beep(n.even? ? 440.5 : 880)
      end
    end
    refused("beep(n * 1.5)", words, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        beep(n * 1.5)
      end
    end
  end

  def test_a_wave_pitch_the_game_picks_with_a_fraction_is_refused_in_plain_words
    refused("wave at a picked fraction", /frequency \(440\)\. You gave a number that the game works out/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        wave :sine, (n.even? ? 440.5 : 880)
      end
    end
  end

  # A name that holds a number and an Array is refused, and the words say to use two names.
  def test_one_name_for_a_number_and_an_array_is_refused_with_two_names
    refused("an Array's name given a number", /`@movers`, which holds an Array, then is given whole numbers.*use two names/m) do
      screen :bitmap
      thinker = Thinker.new
      game_loop { fill_rect 0, 0, thinker.step + 1, 1, :white }
    end
    refused("a number's name given an Array", /holds whole numbers, then is given an Array.*use two names/m) do
      screen :bitmap
      movers = 0
      game_loop do
        movers = [movers, 1] if pressed(:a)
        fill_rect 0, 0, 2, 1, :white
      end
    end
  end

  # A game that plays a sound has its sound switched on (TestSoundSwitchedOn), a name
  # picked as it plays among the sounds that do so.
  def test_a_picked_name_switches_the_sound_on
    game = proc do |line|
      proc do
        screen :bitmap
        define_sound :a, frequency: 440
        define_sound :b, frequency: 880
        n = 0
        game_loop do
          n += 1
          instance_exec(n, &line) if n < 20
        end
      end
    end
    picked = game.call(proc { |n| beep(n.even? ? :a : :b) })
    written = game.call(proc { |n| if n.even? then beep(:a) else beep(:b) end })

    assert_sounds_alike picked, written
  end
end
