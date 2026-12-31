# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "first_pass_presses"

# Save data: a record is a group of the game's own state — variables and lists — kept in the
# cartridge's save memory when the game says so, and put back when the game says so. Unlike a
# `save_var`, nothing is written until the game asks: a player who turns the console off
# without saving finds the game as it was when they last saved.
#
# The interpreter's save memory outlives the interpreter: handing the same store to a second
# run is turning the console off and on again.
#
# The Advance's cartridge playing the same games in the emulator is in
# test/lowering/gba/vblank/builder/test_save_data_cartridge.rb, and the power cut off part way
# through a save, which only the interpreter can do, in
# test/interpreter/vblank/builder/test_save_data_interpreter.rb.

# The games all three files play, and how they play them.
module SaveDataGames
  include CompiledProgram
  include VBlank::Console::Hardware
  include FirstPassPresses

  private def built(&block)
    builder = VBlank::Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    builder.program
  end

  # The buttons these games give a job before starting a new game.
  BUTTONS_WITH_JOBS = %i[a b start up down left right].freeze

  # The button that starts a new game: select, or C on a Genesis pad, which has no SELECT. Every
  # other button already has a job, and a game cannot read a button its console lacks.
  private def new_game_button = (VBlank::Console.described(game_console).buttons - BUTTONS_WITH_JOBS).first

  # A game with one save: A saves, B changes the hearts without saving, L loads. It loads
  # what is saved as it boots, and keeps whether the copy is good in a variable a test reads.
  private def one_save
    built do
      screen :tiled, backdrop: :black
      hearts = 3
      items = list :items, capacity: 4, width: :byte
      was_good = 0
      progress = save_data(:progress) { keep hearts, items }
      booted = 0
      game_loop do
        if booted == 0
          was_good = 1 if progress[0].good?
          progress[0].load
          booted = 1
        end
        if pressed(:a)
          hearts = 7
          items.push 200
          progress[0].save
        end
        hearts = 9 if pressed(:b)
        progress[0].load if pressed(:start)
      end
    end
  end

  private def play(program, store, pressing: {}, frames: 6)
    game_player(save: store).input_each_frame(&presses_from_first_pass(pressing)).run(program, frames: frames)
  end

  # Three save files, picked by a number the game works out. Each button does one thing to the
  # file `slot` names: A saves the hearts into it, B erases it, L loads it, R copies file 0
  # over it, SELECT (new_game_button) starts a new game (the kept things back as they were
  # declared), and UP and DOWN move the slot. What each file holds is read without loading it.
  # `hearts` stays a `var` here and in the games that read these saves: a record is read across
  # builds, so what each one keeps is declared alike.
  private def three_files
    new_game = new_game_button
    built do
      screen :tiled, backdrop: :black
      hearts = var :hearts, 3
      name = list :name, capacity: 3, width: :byte
      slot = 0
      files = save_data(:file, copies: 3) { keep hearts, name }
      shown = [0, 0, 0]
      states = [0, 0, 0]
      stray = 0
      game_loop do
        slot += 1 if pressed(:up)
        slot -= 1 if pressed(:down)
        if pressed(:a)
          hearts = slot + 10
          name.push slot
          files[slot].save
        end
        files[slot].erase if pressed(:b)
        files[slot].load if pressed(:start)
        files.copy 0, to: slot if pressed(:left)
        files.reset if pressed(new_game)
        if pressed(:right)
          hearts = 99
          files[slot].save
        end
        3.times do |n|
          shown[n] = files[n].peek(hearts)
          states[n] = 0 if files[n].empty?
          states[n] = 1 if files[n].erased?
          states[n] = 2 if files[n].good?
          states[n] = 3 if files[n].damaged?
        end
        stray = 1 if files[slot + 5].good?
      end
    end
  end

  # Presses one frame apart, so each is its own press. A pass that saves or resets can take
  # several frames on a console that writes its save memory a piece at a time (the Color), and
  # two presses made while one pass runs are both seen by the next: +apart+ frames keep them in
  # passes of their own there.
  private def presses(*buttons, apart: 2) = buttons.each_with_index.to_h { |button, i| [(i * apart) + 2, button] }

  private def files_after(store, *buttons)
    play(three_files, store, pressing: presses(*buttons), frames: (buttons.length * 2) + 4)
  end

  # A file-select screen shows each file's name, which is a list: read it item by item from the
  # copy, with the game's own list left alone.
  private def names_peeked
    proc do
      screen :tiled
      # A full build refuses a tiled screen with nothing on it.
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [0, 0]
      hearts = var :hearts, 3
      name = list :name, capacity: 3, width: :byte
      files = save_data(:file, copies: 3) { keep hearts, name }
      first = 0
      length = 0
      none = 0
      total = 0
      game_loop do
        total = (hearts * 2) + 1
        first = files[1].peek(name)[0]
        total += first if first > 0
        length = files[1].peek(name).length
        none = files[2].peek(name).length
        total += length + none
      end
    end
  end

  # The random numbers are part of a save. A game that saves mid-level and loads again must
  # roll what it would have rolled from there — the guard that was going to miss still misses.
  # UP churns the numbers, A saves, B rolls into `rolled`, L loads. Rolled once after the save,
  # churned again, loaded, rolled again: the two rolls are the same number.
  private def rolling_after_a_load
    new_game = new_game_button
    built do
      screen :tiled, backdrop: :black
      hearts = 3
      rolled = 0
      first = 0
      files = save_data(:file) { keep hearts, random_numbers }
      game_loop do
        roll :churned, 1..1000 if pressed(:up)
        files[0].save if pressed(:a)
        if pressed(:b)
          rolled = rand(1..1000)
          first = rolled if first == 0
        end
        files[0].load if pressed(:start)
        files.reset if pressed(new_game)
      end
    end
  end

  ROLLING = %i[up up up a b up up start b].freeze

  # A pool is part of a save: every guard, where it was, how hurt, and which slots were free,
  # so a load puts the same guards back in the same slots and the next one spawned lands where
  # it would have. A spawns three and removes the middle one, then saves; B hurts them all,
  # spawns one and removes another; L loads; R spawns one more; SELECT starts a new game.
  # `signature` sums each live guard by its slot, so two pools read the same only when every
  # guard is in the same slot with the same numbers.
  private def guards_saved(keeping: :pool)
    new_game = new_game_button
    compiled_program do
      screen :tiled, backdrop: :black
      guards = pool :guard, x: 0, hp: 0, capacity: 4
      signature = 0
      files = save_data(:file)
      keeping == :pool ? files.keep(guards) : files.keep(guards.field(:hp))
      game_loop do
        if pressed(:a)
          [[1, 5], [2, 6], [3, 7]].each { |x, hp| guards.spawn(x: x, hp: hp) }
          guards.each { |g| g.remove if g.x == 2 }
          files[0].save
        end
        if pressed(:b)
          guards.each { |g| g.hp += 10 }
          guards.spawn(x: 9, hp: 9)
          guards.each { |g| g.remove if g.x == 1 }
        end
        files[0].load if pressed(:start)
        guards.spawn(x: 4, hp: 8) if pressed(:left)
        files.reset if pressed(new_game)
        signature = 0
        guards.each { |g| signature += (g.index + 1) * ((g.x * 100) + g.hp) }
      end
    end
  end

  private def guards_after(*buttons, keeping: :pool)
    play(guards_saved(keeping: keeping), VBlank::IR::SaveImage.new, pressing: presses(*buttons, apart: 4), frames: (buttons.length * 4) + 6)
  end

  # A pool whose instances face and flap keeps which way each one faces: A faces the guard
  # left and saves, B faces it right, L loads — and it is drawn facing left again, in the same
  # picture as a game that never pressed B. The flap is slow enough not to step in the run,
  # since a load rightly puts the flap back where the save found it too.
  private def facing_guards
    compiled_program do
      screen :tiled
      %i[l1 l2 r1 r2].each { |pose| image(pose, "#" => :white) { "########\n" * 8 } }
      guards = pool :guard, x: 0, y: 0, capacity: 2, rate: 60, facing: { left: %i[l1 l2], right: %i[r1 r2] }
      files = save_data(:file)
      files.keep guards
      guards.spawn(x: 20, y: 20)
      game_loop do
        if pressed(:a)
          guards.each { |g| g.face :left }
          files[0].save
        end
        guards.each { |g| g.face :right } if pressed(:b)
        files[0].load if pressed(:start)
      end
    end
  end

  # A file screen declared before the gameplay it saves. The record is declared with nothing in
  # it and used straight away — saved, loaded, erased, copied, peeked at by name — and what it
  # keeps is added later, by the code that owns it: the hearts and the name each by a routine
  # of its own, whose body is built after the screen's. The buttons are three_files' buttons,
  # so the two games are played the same way and must come out the same.
  private def file_screen_first
    new_game = new_game_button
    built do
      screen :tiled, backdrop: :black
      files = save_data :file, copies: 3
      slot = 0
      shown = [0, 0, 0]
      states = [0, 0, 0]
      lengths = [0, 0, 0]
      firsts = [0, 0, 0]
      name = list :name, capacity: 3, width: :byte # a list is made where it is written
      game_loop do
        slot += 1 if pressed(:up)
        slot -= 1 if pressed(:down)
        if pressed(:a)
          call :play
          files[slot].save
        end
        files[slot].erase if pressed(:b)
        files[slot].load if pressed(:start)
        files.copy 0, to: slot if pressed(:left)
        files.reset if pressed(new_game)
        3.times do |n|
          shown[n] = files[n].peek(:hearts)
          lengths[n] = files[n].peek(:name).length
          firsts[n] = files[n].peek(:name)[0]
          states[n] = 2 if files[n].good?
          states[n] = 1 if files[n].erased?
        end
      end
      func :play do
        hearts = var :hearts, 3
        files.keep hearts
        hearts = slot + 10
        call :name_it
      end
      func :name_it do
        files.keep name
        name.push slot
      end
    end
  end

  private def screen_first_after(store, *buttons)
    play(file_screen_first, store, pressing: presses(*buttons), frames: (buttons.length * 2) + 4)
  end

  # A whole game's progress: three files of 1204 bytes each — a thousand and more flags packed
  # into a list — beside a small settings record of its own. A saves file 2 and the settings,
  # B scrambles the flags, L loads file 2 back.
  private def full_size
    built do
      screen :tiled, backdrop: :black
      flags = list :flags, capacity: 1196, width: :byte
      hearts = 3
      speed = 1
      files = save_data(:file, copies: 3) { keep hearts, flags }
      settings = save_data(:settings) { keep speed }
      checked = 0
      settings[0].load
      game_loop do
        if pressed(:a)
          repeat(1196) { |i| flags.push i & 0x7F }
          hearts = 20
          speed = 3
          files[2].save
          settings[0].save
        end
        repeat(1196) { |i| flags[i] = 0 } if pressed(:b)
        if pressed(:start)
          files[2].load
          checked = flags[1195] + flags[5] + hearts
        end
      end
    end
  end

  # A save runs in the background. A full-size file is written a piece at a time over several
  # passes of the game loop, so the game never stands still for it, and `saving?` holds from
  # the moment it is asked for until the last piece is in. A copy made good at power-on shows
  # the save arrived whole.
  private def a_big_save
    built do
      screen :bitmap
      flags = list :flags, capacity: 1196, width: :byte
      files = save_data(:file) { keep flags }
      was_good = 0
      saving_passes = 0
      booted = 0
      game_loop do
        if booted == 0
          was_good = 1 if files[0].good?
          files[0].load
          booted = 1
        end
        if pressed(:a)
          repeat(1196) { |i| flags.push i & 0x7F }
          files[0].save
        end
        saving_passes += 1 if files.saving?
      end
    end
  end

  # The save holds the moment it was asked for. The game goes on while a big save is written,
  # and what it changes on the passes after — hearts down, a flag cleared — is not in the save.
  private def changes_while_saving
    built do
      screen :bitmap
      flags = list :flags, capacity: 1196, width: :byte
      hearts = 3
      files = save_data(:file) { keep hearts, flags }
      files[0].load
      game_loop do
        if pressed(:a)
          repeat(1196) { |i| flags.push 5 }
          hearts = 12
          files[0].save
        end
        if files.saving?
          hearts -= 1
          flags[1195] = 0
        end
      end
    end
  end

  # What a save asked for while another is in hand does, which the record says with `when_busy:`.
  # A saves 10 and then 20 into the same copy, in one pass, and counts the passes `saving?` held.
  private def two_saves(when_busy)
    built do
      screen :bitmap
      flags = list :flags, capacity: 1196, width: :byte
      hearts = 3
      files = save_data(:file, when_busy: when_busy) { keep hearts, flags }
      saving_passes = 0
      refused = 0
      files[0].load
      game_loop do
        if pressed(:a)
          hearts = 10
          files[0].save
          hearts = 20
          files[0].save
          refused = 1 if files.failed?
        end
        saving_passes += 1 if files.saving?
      end
    end
  end

  private def after_two_saves(when_busy)
    store = VBlank::IR::SaveImage.new
    run = play(two_saves(when_busy), store, pressing: { 2 => :a }, frames: 30)
    [run, play(two_saves(when_busy), store, frames: 2)]
  end

  # A record keeps its place when the game changes around it. A game that ships and is then
  # updated — a setting added, the records declared in another order, a fourth file — must
  # find the player's saves where the last build left them. Only a record whose own contents
  # changed reads as empty.
  #
  # Each build below keeps :settings and :file; A saves 42 and 43 into files 0 and 1 and 7
  # into the settings. What each build finds is read without loading.
  # `var`: later builds read what earlier ones saved, and `keep` is handed these through a Hash
  # and a splat, which plain numbers refuse.
  private def version(settings: %i[speed], order: %i[settings file], copies: 2, extra: {})
    built do
      screen :tiled, backdrop: :black
      state = { speed: var(:speed, 1), volume: var(:volume, 5), hearts: var(:hearts, 3) }
      extra.each { |name, capacity| state[name] = list(name, capacity: capacity, width: :byte) }
      declare = {
        settings: -> { save_data(:settings) { keep(*settings.map { |name| state.fetch(name) }) } },
        file: -> { save_data(:file, copies: copies) { keep state[:hearts] } }
      }
      extra.each_key { |name| declare[name] = -> { save_data(name) { keep state.fetch(name) } } }
      records = order.to_h { |name| [name, declare.fetch(name).call] }
      files = records.fetch(:file)
      settings_record = records.fetch(:settings)
      shown = [-1, -1, -1, -1]
      kept_speed = -1
      game_loop do
        if pressed(:a)
          state[:hearts] = 42
          files[0].save
          state[:hearts] = 43
          files[1].save if copies > 1
          state[:hearts] = 44
          files[2].save if copies > 2
          state[:speed] = 7
          settings_record[0].save
        end
        copies.times { |n| shown[n] = files[n].peek(state[:hearts]) }
        kept_speed = settings_record[0].peek(state[:speed])
      end
    end
  end

  private def saved_by_the_first_build
    VBlank::IR::SaveImage.new.tap { |store| play(version, store, pressing: { 2 => :a }, frames: 12) }
  end

  # A record named like the framework's own save machinery — the table saying where each
  # record lives (:table, and the :places it works them out in) and the queue that writes
  # saves a piece at a time (:jobs) — is a record like any other. Each keeps a number of its
  # own, with a plain record before and after them, and every one has to come back holding
  # its own number after the power goes off.
  NAMED_LIKE_THE_FRAMEWORK = %i[first places jobs table last].freeze

  private def records_named_like_the_framework
    built do
      screen :tiled, backdrop: :black
      kept_first = 0
      kept_places = 0
      kept_jobs = 0
      kept_table = 0
      kept_last = 0
      # A line each: two calls of `keep` on one line cannot keep two plain numbers.
      records = [save_data(:first) { keep kept_first },
                 save_data(:places) { keep kept_places },
                 save_data(:jobs) { keep kept_jobs },
                 save_data(:table) { keep kept_table },
                 save_data(:last) { keep kept_last }]
      records.each { |record| record[0].load }
      game_loop do
        if pressed(:a)
          kept_first = 10
          kept_places = 11
          kept_jobs = 12
          kept_table = 13
          kept_last = 14
          records.each { |record| record[0].save }
        end
      end
    end
  end

  # --- what a save puts in save memory, byte by byte ---
  #
  # Everything above asks the game whether its saves came back. These read save memory itself,
  # because what keeps a save safe is where each part goes and in WHAT ORDER it is written, and
  # a mistake in either can still read back right until the power goes off at the wrong moment.

  Layout = VBlank::IR::SaveLayout

  # A record of a variable and a list of half-words, saved with A. `var`: the tests below read the
  # bytes at fixed places, so the order of what the record keeps is pinned.
  private def header_and_body
    built do
      screen :tiled, backdrop: :black
      hearts = var :hearts, 0
      items = list :items, capacity: 3, width: :half
      file = save_data(:file) { keep hearts, items }
      game_loop do
        if pressed(:a)
          hearts = 7
          items.push 300
          items.push(-2)
          file[0].save
        end
      end
    end
  end

  # The body is a word for the hearts, then the list: its length in a word and three half-word
  # slots — 4 + 4 + 6 bytes.
  HEADER_AND_BODY_BODY = 14

  # Where the first half holding a marker starts, at or after +from+.
  private def half_with_marker(store, from)
    (from...(Layout::START + Layout::SIZE)).step(4).find { |at| store.word(at) == Layout::MARKER } or
      flunk("no half with the marker after #{from}")
  end

  # --- friendly errors ---

  private def refused(&block)
    assert_raises(ArgumentError) { built { screen :tiled; instance_eval(&block) } }.message
  end
end

# The `var` lines in this file stay: refusals above the game loop, and lines on hand-built trees.
class TestSaveData < Minitest::Test
  include SaveDataGames

  def test_a_saved_record_comes_back_after_the_power_goes_off
    store = SaveImage.new
    play(one_save, store, pressing: { 2 => :a })
    back = play(one_save, store)

    assert_equal 7, back[:hearts]
    assert_equal [-56], back.list(:items), "a byte slot reads 200 back the way the console does"
    assert_equal 1, back[:was_good]
  end

  def test_nothing_is_kept_until_the_game_saves
    store = SaveImage.new
    play(one_save, store, pressing: { 2 => :b })
    back = play(one_save, store)

    assert_equal 3, back[:hearts], "the change was never saved"
    assert_equal 0, back[:was_good], "a copy nothing ever saved is not good"
  end

  def test_a_change_after_saving_is_not_kept
    store = SaveImage.new
    play(one_save, store, pressing: { 2 => :a, 4 => :b })
    assert_equal 7, play(one_save, store)[:hearts]
  end

  def test_loading_puts_back_what_was_saved
    run = play(one_save, SaveImage.new, pressing: { 2 => :a, 3 => :b, 4 => :start })
    assert_equal 7, run[:hearts]
  end

  def test_each_copy_keeps_its_own_save_and_can_be_read_without_loading
    store = SaveImage.new
    files_after(store, :a, :up, :a, :up, :a)
    back = files_after(store)

    assert_equal [10, 11, 12], back.list(:shown).first(3)
    assert_equal [2, 2, 2], back.list(:states).first(3)
    assert_equal 3, back[:hearts], "reading a copy does not load it"
  end

  def test_loading_a_copy_picked_by_a_worked_out_number
    store = SaveImage.new
    files_after(store, :a, :up, :a)
    back = files_after(store, :up, :start)

    assert_equal 11, back[:hearts]
    assert_equal [0, 1], back.list(:name), "the list comes back as it was saved"
  end

  def test_an_erased_copy_says_so_and_loads_nothing
    store = SaveImage.new
    files_after(store, :a, :up, :a, :b)
    back = files_after(store, :up, :start)

    assert_equal [2, 1, 0], back.list(:states).first(3), "good, erased, never saved"
    assert_equal 3, back[:hearts], "an erased copy loads nothing"
  end

  def test_one_copy_can_be_copied_over_another
    store = SaveImage.new
    files_after(store, :a, :up, :up, :left)
    back = files_after(store)

    assert_equal [10, 0, 10], back.list(:shown).first(3)
  end

  def test_reset_puts_the_kept_things_back_as_they_were_declared
    run = files_after(SaveImage.new, :a, new_game_button)

    assert_equal 3, run[:hearts]
    assert_empty run.list(:name)
  end

  # A kept list that starts full (`full_of:`) is full again after a reset, as power-on left it,
  # not empty: A writes into it, SELECT starts a new game.
  def test_reset_fills_a_kept_list_that_starts_full_again
    new_game = new_game_button
    game = built do
      screen :tiled, backdrop: :black
      flags = list :flags, capacity: 3, width: :byte, full_of: 1
      files = save_data(:files) { keep flags }
      game_loop do
        flags[0] = 9 if pressed(:a)
        files.reset if pressed(new_game)
      end
    end
    run = play(game, SaveImage.new, pressing: presses(:a, new_game), frames: 8)

    assert_equal [1, 1, 1], run.list(:flags)
  end

  def test_a_copy_number_the_record_does_not_have_does_nothing
    store = SaveImage.new
    files_after(store, :down, :a)
    back = files_after(store)

    assert_equal [0, 0, 0], back.list(:states).first(3), "copy -1 is none of them"
    assert_equal 0, back[:stray]
  end

  def test_a_kept_list_can_be_read_from_a_copy_without_loading_it
    store = SaveImage.new
    files_after(store, :up, :a) # copy 1 holds the name [1]
    run = play(built(&names_peeked), store)

    assert_equal [1, 1, 0], [run[:first], run[:length], run[:none]]
    assert_empty run.list(:name)
  end

  # A list read item by item from several places, among other expressions, is still no
  # expression left unused, so the build's checks pass it and the game reads what it saved.
  def test_a_kept_list_peeked_from_several_places_builds_and_reads_alike
    store = SaveImage.new
    files_after(store, :up, :a)
    oracle = play(built(&names_peeked), store.dup)
    VBlank.build("PEEKS", console: :gba, out: StringIO.new, err: StringIO.new, &names_peeked)

    readings = %i[first length none total]
    assert_equal [1, 1, 0, 9], readings.map { |name| oracle[name] }
  end

  def test_a_load_puts_the_random_numbers_back_on_both_backends
    oracle = play(rolling_after_a_load, SaveImage.new, pressing: presses(*ROLLING), frames: (ROLLING.length * 2) + 4)
    refute_equal 0, oracle[:first]
    assert_equal oracle[:first], oracle[:rolled], "the roll after the load is the roll after the save"
  end

  # A new game is not a replay: putting the kept things back leaves the numbers rolling on.
  def test_a_reset_leaves_the_random_numbers_rolling_on
    run = play(rolling_after_a_load, SaveImage.new, pressing: presses(:b, new_game_button, :b), frames: 10)
    refute_equal run[:first], run[:rolled]
  end

  def test_keeping_the_random_numbers_in_two_records_is_a_friendly_error
    message = refused do
      save_data(:f) { keep random_numbers }
      save_data(:g) { keep random_numbers }
    end
    assert_match(/save_data :g keeps the random numbers, and save_data :f keeps them too/, message)
  end

  def test_a_load_puts_a_pool_back_slot_for_slot
    undisturbed = guards_after(:a, :left)
    loaded = guards_after(:a, :b, :start, :left)

    assert_equal undisturbed.pool(:guard, :x), loaded.pool(:guard, :x)
    assert_equal undisturbed.pool(:guard, :hp), loaded.pool(:guard, :hp)
    assert_equal 3, loaded.pool(:guard, :x).compact.length
    assert_equal undisturbed[:signature], loaded[:signature]
  end

  # A new game empties the pool, and the pool still works afterwards.
  def test_a_reset_empties_a_kept_pool_and_it_still_spawns
    run = guards_after(:a, new_game_button, :left)
    assert_equal [4], run.pool(:guard, :x).compact
    assert_equal [8], run.pool(:guard, :hp).compact
  end

  # One field kept on its own comes back; the rest of the pool is left as the game has it.
  def test_one_field_of_a_pool_can_be_kept_on_its_own
    run = guards_after(:a, :b, :start, keeping: :field)
    hurt_again = guards_after(:a, :b, keeping: :field)

    assert_equal hurt_again.pool(:guard, :x), run.pool(:guard, :x), "where they stand is not kept"
    saved_hp = guards_after(:a, keeping: :field).pool(:guard, :hp)
    live = run.pool(:guard, :x).each_index.select { |slot| saved_hp[slot] && run.pool(:guard, :x)[slot] }
    assert_equal live.map { |slot| saved_hp[slot] }, live.map { |slot| run.pool(:guard, :hp)[slot] }
  end

  def test_a_load_puts_back_which_way_each_pooled_thing_faces
    undisturbed = play(facing_guards, SaveImage.new, pressing: presses(:a), frames: 11)
    loaded = play(facing_guards, SaveImage.new, pressing: presses(:a, :b, :start), frames: 11)

    assert_equal undisturbed.sprites(:guard).map(&:picture), loaded.sprites(:guard).map(&:picture)
    assert_equal :l1, loaded.sprites(:guard).first.picture
  end

  def test_a_pool_kept_twice_is_a_friendly_error
    message = refused { g = pool :guard, hp: 0, capacity: 4; save_data(:f).keep(g); save_data(:h).keep(g) }
    assert_match(/save_data :h keeps pool :guard, and save_data :f keeps it too/, message)

    message = refused { g = pool :guard, hp: 0, capacity: 4; save_data(:f).keep(g); save_data(:h).keep(g.field(:hp)) }
    assert_match(/save_data :h keeps field :hp of pool :guard, and save_data :f keeps it too/, message)
  end

  def test_a_field_a_pool_does_not_have_is_a_friendly_error
    message = refused { g = pool :guard, hp: 0, capacity: 4; save_data(:f).keep(g.field(:armour)) }
    assert_match(/pool :guard has no field :armour/, message)
    assert_match(/It has :hp/, message)
  end

  def test_a_record_declared_before_what_it_keeps_saves_loads_and_peeks
    store = SaveImage.new
    screen_first_after(store, :a, :up, :a)
    back = screen_first_after(store)

    assert_equal [10, 11, 0], back.list(:shown).first(3)
    assert_equal [1, 2, 0], back.list(:lengths).first(3)
    assert_equal [0, 0, 0], back.list(:firsts).first(3)
    assert_equal [2, 2, 0], back.list(:states).first(3)

    loaded = screen_first_after(store, :up, :start)
    assert_equal 11, loaded[:hearts]
    assert_equal [0, 1], loaded.list(:name)
  end

  def test_a_record_declared_before_what_it_keeps_erases_copies_and_resets
    store = SaveImage.new
    screen_first_after(store, :a, :up, :up, :left, :down, :b)
    back = screen_first_after(store)

    assert_equal [10, 0, 10], back.list(:shown).first(3)
    assert_equal [2, 1, 2], back.list(:states).first(3)
    assert_equal 3, screen_first_after(SaveImage.new, :a, new_game_button)[:hearts]
  end

  # Keeping the same things in the same order, a record filled in later is the same record as
  # one written with a block — so saves made by either build load in the other.
  def test_a_record_filled_in_later_reads_saves_the_block_form_made
    store = SaveImage.new
    files_after(store, :a, :up, :a)
    back = screen_first_after(store)

    assert_equal [10, 11, 0], back.list(:shown).first(3)
  end

  # A save says whether it worked. `saving?` holds from the moment one is asked for until it is
  # written, and then `failed?` holds when what was written did not read back.
  def test_a_save_says_it_worked
    run = files_after(SaveImage.new, :a)
    outcome = built do
      screen :tiled, backdrop: :black
      hearts = 3
      files = save_data(:file) { keep hearts }
      worked = 0
      busy_at_first = 0
      busy = 0
      files[0].save
      first_pass = 1
      game_loop do
        busy_at_first = 1 if first_pass == 1 && files.saving?
        first_pass = 0
        if files.saving?
          busy = 1
        else
          busy = 0
        end
        if files.failed?
          worked = 2
        else
          worked = 1
        end
      end
    end
    after = play(outcome, SaveImage.new)

    assert_equal [1, 0, 1], [after[:busy_at_first], after[:busy], after[:worked]]
    assert_equal 10, run[:hearts]
  end

  def test_three_full_size_files_and_settings_on_both_backends
    store = SaveImage.new
    play(full_size, store, pressing: { 2 => :a, 4 => :b, 6 => :start }, frames: 16)
    back = play(full_size, store, pressing: { 2 => :start }, frames: 4)
    assert_equal 3, back[:speed], "the settings record is kept apart from the files"
    assert_equal (1195 & 0x7F) + 5 + 20, back[:checked]
  end

  def test_a_big_save_runs_over_several_passes_while_the_game_goes_on
    store = SaveImage.new
    run = play(a_big_save, store, pressing: { 2 => :a }, frames: 30)
    assert_includes 3..10, run[:saving_passes], "the save spreads over a handful of passes"

    back = play(a_big_save, store, frames: 2)
    assert_equal 1, back[:was_good], "and arrives whole"
    assert_equal [1195 & 0x7F, 1196], [back.list(:flags).last, back.list(:flags).length]
  end

  def test_a_save_holds_the_moment_it_was_asked_for
    store = SaveImage.new
    run = play(changes_while_saving, store, pressing: { 2 => :a }, frames: 20)
    assert_operator run[:hearts], :<, 12, "the game went on changing things while it saved"

    back = play(changes_while_saving, store, frames: 2)
    assert_equal [12, 5], [back[:hearts], back.list(:flags).last]
  end

  # Reading a copy finishes its save first. A peek on the line after a save — a file screen
  # shown straight after saving — reads what was just saved, not what was there before.
  def test_reading_a_copy_straight_after_saving_it_reads_the_save
    program = built do
      screen :bitmap
      flags = list :flags, capacity: 1196, width: :byte
      hearts = 3
      files = save_data(:file) { keep hearts, flags }
      seen = 0
      game_loop do
        if pressed(:a)
          hearts = 12
          files[0].save
          seen = files[0].peek(hearts)
        end
      end
    end
    assert_equal 12, play(program, SaveImage.new, pressing: { 2 => :a })[:seen]
  end

  def test_a_second_save_waits_its_turn_by_default
    run, back = after_two_saves(:wait)
    assert_equal [20, 0], [back[:hearts], run[:refused]]
  end

  def test_a_newer_save_can_replace_the_one_not_yet_written
    waited, = after_two_saves(:wait)
    run, back = after_two_saves(:replace)
    assert_equal 20, back[:hearts]
    assert_operator run[:saving_passes], :<, waited[:saving_passes], "only one save was written"
  end

  # `finished?` holds for the one pass after a job of the record is written — once a save, so a
  # game can show "Saved!" on it — and never while one is still being written.
  def test_a_record_says_on_one_pass_that_its_save_just_finished
    program = built do
      screen :bitmap
      flags = list :flags, capacity: 1196, width: :byte
      files = save_data(:file) { keep flags }
      finished_passes = 0
      overlap = 0
      game_loop do
        files[0].save if pressed(:a)
        if pressed(:b)
          files[0].save
          files[0].erase
        end
        finished_passes += 1 if files.finished?
        overlap = 1 if files.finished? && files.saving?
      end
    end
    once = play(program, SaveImage.new, pressing: { 2 => :a }, frames: 20)
    twice = play(program, SaveImage.new, pressing: { 2 => :b }, frames: 30)

    assert_equal [1, 0], [once[:finished_passes], once[:overlap]]
    assert_equal 2, twice[:finished_passes], "each of two jobs says so when it is written"
  end

  def test_a_save_asked_for_while_busy_can_be_refused
    run, back = after_two_saves(:refuse)
    assert_equal [10, 1], [back[:hearts], run[:refused]]
  end

  def test_a_record_keeps_its_saves_when_one_declared_before_it_grows
    back = play(version(settings: %i[speed volume]), saved_by_the_first_build)

    assert_equal [42, 43], back.list(:shown).first(2), "the files are where they were"
    assert_equal 0, back[:kept_speed], "the settings changed, so their old save reads as empty"
  end

  def test_records_declared_in_another_order_keep_their_saves
    back = play(version(order: %i[file settings]), saved_by_the_first_build)

    assert_equal [42, 43, 7], [*back.list(:shown).first(2), back[:kept_speed]]
  end

  def test_a_record_given_more_copies_keeps_the_ones_it_had
    back = play(version(copies: 4), saved_by_the_first_build)

    assert_equal [42, 43, 0, 0], back.list(:shown).first(4)
    assert_equal 7, back[:kept_speed]
  end

  def test_a_record_given_fewer_copies_keeps_the_ones_that_are_left
    back = play(version(copies: 1), saved_by_the_first_build)

    assert_equal [42, 7], [back.list(:shown).first, back[:kept_speed]]
  end

  # A copy one build dropped is gone: a later build that has that copy again finds it empty,
  # not holding what was saved there before it was dropped.
  def test_a_copy_given_back_after_it_was_dropped_is_empty
    store = SaveImage.new
    play(version(copies: 3), store, pressing: { 2 => :a }, frames: 12)
    play(version(copies: 2), store)
    back = play(version(copies: 3), store)

    assert_equal [42, 43, 0], back.list(:shown).first(3)
  end

  # A saves the hearts into :file. The first version of the game also has a big :diary, declared
  # before it. The update drops the diary and adds a bigger :album, and no gap is big enough for
  # that until :file is slid down to the start of save data.
  private def hearts_game(updated:)
    VBlank.game("HEARTS", consoles: [game_console]) do
      screen :tiled, backdrop: :black
      hearts = 3
      new_hearts = updated ? 8 : 7
      pages = list :pages, capacity: 1000, width: :byte
      save_data(:diary, copies: 5) { keep pages } unless updated
      file = save_data(:file) { keep hearts }
      save_data(:album, copies: 10) { keep pages } if updated
      shown = -1
      game_loop do
        if pressed(:a)
          hearts = new_hearts
          file[0].save
        end
        shown = file[0].peek(hearts)
      end
    end.program(console: game_console)
  end

  def test_a_save_made_after_an_update_moved_its_record_is_there_at_the_next_power_on
    store = SaveImage.new
    play(hearts_game(updated: false), store, pressing: { 2 => :a }, frames: 30)
    update = play(hearts_game(updated: true), store, pressing: { 2 => :a }, frames: 30)
    moved_to = store.table.find { |row| row.key == Layout.record_key(:file) }.at
    next_time = play(hearts_game(updated: true), store, frames: 30)

    assert_equal Layout::PACKED.data_start, moved_to, "the update did not move the record"
    assert_equal [8, 8], [update[:shown], next_time[:shown]]
  end

  def test_records_named_like_the_framework_keep_their_own_saves
    store = SaveImage.new
    play(records_named_like_the_framework, store, pressing: { 2 => :a }, frames: 12)
    back = play(records_named_like_the_framework, store)

    assert_equal [10, 11, 12, 13, 14], NAMED_LIKE_THE_FRAMEWORK.map { |name| back[:"kept_#{name}"] }
  end

  # --- what a save puts in save memory, byte by byte (the games are in the module above) ---

  def test_a_saved_half_holds_its_header_and_body_where_the_layout_says
    store = SaveImage.new
    play(header_and_body, store, pressing: { 2 => :a }, frames: 12)
    half = half_with_marker(store, Layout::PACKED.data_start)
    body = store.read_bytes(half + Layout::HEADER, HEADER_AND_BODY_BODY)

    assert_equal 1, store.word(half + Layout::SEQUENCE_AT), "the first save of a copy"
    assert_equal Layout::SAVED, store.word(half + Layout::KIND_AT)
    assert_equal Layout.checksum(body), store.word(half + Layout::CHECKSUM_AT)
    assert_equal [7, 0, 0, 0], body[0, 4], "the hearts, first, as a word"
    assert_equal [2, 0, 0, 0], body[4, 4], "then the list's length"
    assert_equal [300 & 0xFF, 300 >> 8, 0xFE, 0xFF], body[8, 4], "then its items, a half-word each"
  end

  # The table of places is written the other way — whole, at power-on — and holds to the
  # same header.
  def test_the_table_of_places_holds_the_same_header
    store = SaveImage.new
    play(header_and_body, store)
    table = Layout::PACKED.table_at
    body_bytes = Layout::TABLE_COLUMNS.length * (4 + (Layout::TABLE_ROWS * 4))

    assert_equal Layout::MARKER, store.word(table)
    assert_equal Layout::SAVED, store.word(table + Layout::KIND_AT)
    assert_equal Layout.checksum(store.read_bytes(table + Layout::HEADER, body_bytes)),
                 store.word(table + Layout::CHECKSUM_AT)
  end

  # A save writes save memory at all; that the Advance's cartridge writes the same bytes is
  # checked in the cartridge's file.
  def test_the_console_writes_the_same_bytes_as_the_interpreter
    store = SaveImage.new
    play(one_save, store, pressing: { 2 => :a })

    written = store.written.keys.sort
    refute_empty written
  end

  # --- friendly errors ---

  # `var`, where one is left below: the refusal names a `var`'s handle, or what was worked out
  # from one, and a plain number there is its value.
  def test_what_a_record_cannot_keep_is_a_friendly_error
    assert_match(/a number worked out from other things/, refused { hearts = var :hearts, 3; save_data(:f) { keep hearts + 1 } })
    assert_match(/an Array the game changes/, refused { save_data(:f) { keep 5 } })
    assert_match(/is a `save_var`/, refused { best = save_var :best, 0; save_data(:f) { keep best } })
    assert_match(/save_data :g keeps it too|keeps it\s+too/,
                 refused do
                   h = 0
                   save_data(:f) { keep h }
                   save_data(:g) { keep h }
                 end)
  end

  def test_a_record_that_does_not_fit_is_a_friendly_error
    message = refused { big = list :big, capacity: 5000; save_data(:f, copies: 4) { keep big } }
    assert_match(/does not fit in save memory/, message)
    assert_match(/use fewer copies/, message)
  end

  # A name that could run into the framework's own names, or into another record's, is
  # refused rather than quietly sharing a place with them.
  def test_a_name_that_cannot_name_a_record_is_a_friendly_error
    [:_hidden, :"two__words", :trailing_, :"has space", :"9lives"].each do |name|
      message = refused { h = 0; save_data(name) { keep h } }
      assert_match(/cannot name a record/, message, name.inspect)
      assert_match(/:high_scores/, message, "it shows a name that works")
    end
  end

  def test_an_unknown_when_busy_is_a_friendly_error
    message = refused { h = 0; save_data(:f, when_busy: :queue) { keep h } }
    assert_match(/`when_busy: :queue`/, message)
    assert_match(/:wait \(the default/, message)
  end

  def test_more_records_than_the_table_has_rows_for_is_a_friendly_error
    message = refused { 17.times { |n| h = 0; save_data(:"r#{n}") { keep h } } }
    assert_match(/is record 17, and a game can have 16/, message)
  end

  # `var`: `peek` is handed the variable itself, whose name the refusal says.
  def test_a_copy_the_record_does_not_have_is_a_friendly_error
    assert_match(/has 3 copies, counted from 0, so it has no copy 3/,
                 refused { h = 0; save_data(:f, copies: 3) { keep h }[3].save })
    assert_match(/`copies: 0`/, refused { h = 0; save_data(:f, copies: 0) { keep h } })
    assert_match(/does not keep :lives/,
                 refused { h = var :h, 0; lives = var :lives, 3; save_data(:f) { keep h }[0].peek(lives) })
  end

  def test_a_record_that_ends_the_build_keeping_nothing_is_a_friendly_error
    message = refused { files = save_data :file; game_loop { files[0].save } }
    assert_match(/save_data :file keeps nothing/, message)
    assert_match(/`files.keep hearts`|\.keep/, message)
  end

  # A peek written before the record says what it keeps is checked once it does.
  def test_a_peek_at_something_never_kept_is_a_friendly_error
    message = refused do
      files = save_data :file
      shown = 0
      h = 0
      files.keep h
      game_loop { shown = files[0].peek(:lives) }
    end
    assert_match(/does not keep :lives/, message)
    assert_match(/It keeps :h/, message)
  end

  def test_a_peek_read_the_wrong_way_for_what_is_kept_is_a_friendly_error
    as_number = refused do
      files = save_data :file
      shown = 0
      files.keep list(:name, capacity: 3)
      game_loop { shown = files[0].peek(:name) }
    end
    assert_match(/keeps :name as a list/, as_number)
    assert_match(/peek\(:name\)\[i\]/, as_number)

    as_list = refused do
      files = save_data :file
      shown = 0
      hearts = 3
      files.keep hearts
      game_loop { shown = files[0].peek(:hearts).length }
    end
    assert_match(/keeps :hearts as a variable/, as_list)
  end

  def test_keeping_after_the_build_is_settled_is_a_friendly_error
    builder = Builder.new
    files = nil
    builder.instance_eval do
      screen :tiled
      hearts = 3
      files = save_data(:file) { keep hearts }
    end
    builder.finalize_program
    # `var`: `keep` is handed a variable's handle after the record is laid out.
    lives = builder.instance_eval { var :lives, 3 }
    message = assert_raises(ArgumentError) { files.keep lives }.message
    assert_match(/save_data :file is already laid out/, message)
  end

  def test_what_a_record_cannot_keep_is_refused_when_kept_later_too
    assert_match(/is a `save_var`/, refused { files = save_data(:f); files.keep save_var(:best, 0) })
    assert_match(/keeps it\s+too/,
                 refused do
                   h = 0
                   save_data(:f).keep h
                   save_data(:g) { keep h }
                 end)
  end
end
