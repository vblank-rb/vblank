# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# A PlayStation game's save memory on a memory card in the first slot: a file of its own in the
# card's directory, written a frame at a time while the game plays, and no other byte of the card
# touched (psx-spx, "Memory Card Data Format").
class TestPS1MemoryCard < Minitest::Test
  Card = VBlank::Console::PS1Card
  SaveImage = VBlank::IR::SaveImage
  PS1 = VBlank::IR::Backends::PS1
  NAME = Card.name_for("CARD GAME")

  # Saves once, on the first pass: a record and a saved number.
  KEEPER = proc do
    screen :bitmap
    gold = 3
    file = save_data(:file) { keep gold }
    best = save_var :best, 0
    saved = 0
    game_loop do
      if saved == 0
        gold = 77
        file[0].save
        best = 1234
        saved = 1
      end
    end
  end

  # The keeper's record and number, read as the game starts.
  READER = proc do
    screen :bitmap
    gold = 3
    file = save_data(:file) { keep gold }
    best = save_var :best, 0
    file[0].load
    seen = 0
    game_loop { seen = gold + best }
  end

  # Saves 1, then 2 once the card has had time to take the first.
  TWICE = proc do
    screen :bitmap
    gold = 0
    file = save_data(:file) { keep gold }
    passes = 0
    game_loop do
      passes += 1
      if passes == 1
        gold = 1
        file[0].save
      end
      if passes == 200
        gold = 2
        file[0].save
      end
    end
  end

  # Saves and is over at once: the card still takes all of it.
  LAST_SAVE = proc do
    screen :bitmap
    gold = 3
    file = save_data(:file) { keep gold }
    best = save_var :best, 0
    gold = 77
    file[0].save
    best = 1234
    halt
  end

  # The keeper's game once it keeps a big list too, so its file needs more blocks than it had.
  GROWN = proc do
    screen :bitmap
    gold = 3
    file = save_data(:file) { keep gold }
    best = save_var :best, 0
    road = list :road, capacity: 1500, width: :word
    map = save_data(:map) { keep road }
    file[0].load
    seen = 0
    passes = 0
    game_loop do
      seen = gold + best
      passes += 1
      if passes == 2
        road.push 5 while road.length < 1500
        map[0].save
      end
    end
  end

  def test_a_save_reaches_the_card_as_a_file_of_its_own
    card = play(KEEPER, Card.formatted, frames: 200)

    assert_equal [NAME], Card.files(card).map(&:name)
    assert_equal 1, Card.file(card, NAME).blocks.size
    assert_equal "SC", Card.file_bytes(card, NAME).byteslice(0, 2)
    assert_equal interpreter_save(KEEPER), Card.save_memory(card, NAME, 32 * 1024)
    assert_directory_checksums(card)
  end

  def test_a_save_is_loaded_the_next_time_the_game_starts
    store = SaveImage.new
    run_cartridge(KEEPER, store, frames: 8)

    assert_equal 77 + 1234, run_cartridge(READER, store, frames: 4)[:seen]
  end

  def test_a_game_that_is_over_writes_out_its_save
    card = play(LAST_SAVE, Card.formatted, frames: 200)

    assert_equal interpreter_save(LAST_SAVE), Card.save_memory(card, NAME, 32 * 1024)
  end

  def test_the_other_files_of_a_crowded_card_are_left_as_they_were
    before = crowded_card(blocks: 12)
    after = play(KEEPER, before, frames: 200)

    assert_only_own_file_changed(before, after)
    assert_equal interpreter_save(KEEPER), Card.save_memory(after, NAME, 32 * 1024)
  end

  def test_a_full_card_is_left_as_it_is
    before = crowded_card(blocks: Card::FILE_BLOCKS)

    assert_equal before, play(KEEPER, before, frames: 200)
  end

  def test_an_unformatted_card_is_left_as_it_is
    before = "\0".b * Card::SIZE

    assert_equal before, play(KEEPER, before, frames: 200)
  end

  def test_a_card_with_a_broken_directory_frame_is_left_as_it_is
    before = crowded_card(blocks: 3)
    before.setbyte((5 * Card::FRAME) + Card::CHECKSUM_AT, 0x55)

    assert_equal before, play(KEEPER, before, frames: 200)
  end

  # The game plays on with no card, and writes the one put in later.
  def test_with_no_card_the_game_plays_on_and_writes_a_card_put_in_later
    before = Card.formatted
    taken = play(KEEPER, before, frames: 100) { |core, frame| core.take_memory_card_out if frame.zero? }
    assert_equal before, taken

    put = play(KEEPER, before, frames: 400) do |core, frame|
      core.take_memory_card_out if frame.zero?
      core.put_memory_card_in(crowded_card(blocks: 2)) if frame == 100
    end
    assert_only_own_file_changed(crowded_card(blocks: 2), put)
    assert_equal interpreter_save(KEEPER), Card.save_memory(put, NAME, 32 * 1024)
  end

  # Cards changed over while the first is being written: each keeps its other files, whenever it
  # happens.
  def test_cards_changed_over_mid_write_are_both_left_whole
    first = crowded_card(blocks: 2)
    second = crowded_card(blocks: 9, seed: 7)
    [5, 20, 30, 45, 70].each do |at|
      held = nil
      after = play(KEEPER, first, frames: 400) do |core, frame|
        next unless frame == at

        held = core.memory_card
        core.put_memory_card_in(second)
      end

      assert_only_own_file_changed(first, held, being_made: true)
      assert_only_own_file_changed(second, after)
      assert_equal interpreter_save(KEEPER), Card.save_memory(after, NAME, 32 * 1024), "the card put in at frame #{at}"
    end
  end

  # A card put in between two saves is read before anything is written to it.
  def test_a_card_changed_between_saves_is_read_again
    second = crowded_card(blocks: 9, seed: 7)
    after = play(TWICE, Card.formatted, frames: 500) do |core, frame|
      core.put_memory_card_in(second) if frame == 150
    end

    assert_only_own_file_changed(second, after)
    assert_equal 2, kept_gold(TWICE, after)
  end

  # A file of the game's name that this run did not write is another player's game.
  def test_a_card_put_in_with_another_save_of_the_game_is_not_written_over
    other = play(KEEPER, crowded_card(blocks: 2), frames: 200)
    after = play(TWICE, Card.formatted, frames: 500) do |core, frame|
      core.put_memory_card_in(other) if frame == 150
    end

    assert_equal other, after
  end

  # Pulled out at any point of the second save, the card holds a whole save: the first or the
  # second.
  def test_a_card_pulled_out_mid_save_keeps_a_whole_save
    seen = (190..330).step(4).map do |at|
      card = play(TWICE, Card.formatted, frames: at + 20) { |core, frame| core.take_memory_card_out if frame == at }
      kept_gold(TWICE, card)
    end

    assert_empty seen - [1, 2]
    assert_equal [1, 2], seen.uniq, "some cuts land before the second save and some after it"
  end

  def test_an_updated_game_loads_its_old_file_and_grows_it
    old = play(KEEPER, crowded_card(blocks: 4), frames: 200)
    blocks_before = Card.file(old, NAME).blocks
    after = play(GROWN, old, frames: 600)
    grown = Card.file(after, NAME).blocks

    assert_operator grown.size, :>, blocks_before.size
    assert_equal blocks_before, grown.first(blocks_before.size)
    assert_only_own_file_changed(old, after)
    assert_directory_checksums(after)

    store = SaveImage.from_sav(Card.save_memory(after, NAME, 32 * 1024))
    back = run_cartridge(GROWN, store, frames: 2)
    assert_equal 77 + 1234, back[:seen]
  end

  private

  def built(game) = VBlank.build("CARD GAME", console: :ps1, out: StringIO.new, err: StringIO.new, &game)

  # +game+ played on the console with +card+ in the slot, for +frames+ frames; the block is asked
  # before each frame. Gives back the card left.
  def play(game, card, frames:)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.exe")
      built(game).write(path)
      core = VBlank::Diagnostics::Emulator.open_ps1(path)
      begin
        core.memory_card = card
        frames.times do |frame|
          yield core, frame if block_given?
          core.run_frame
        end
        core.memory_card
      ensure
        core.destroy
      end
    end
  end

  def run_cartridge(game, store, frames:)
    PS1::HeadlessRun.new(save: store).run(built(game).built.source_program, frames: frames)
  end

  def interpreter_save(game)
    store = SaveImage.new
    VBlank::IR::Backends::Reference.new(save: store).run(built(game).built.source_program, frames: 60)
    store.to_sav
  end

  # What the game +game+ loads from the save the file on +card+ holds, as the interpreter reads it.
  def kept_gold(game, card)
    save = Card.save_memory(card, NAME, 32 * 1024)
    return 0 unless save

    reader = proc do
      screen :bitmap
      gold = 0
      file = save_data(:file) { keep gold }
      seen = 0
      file[0].load
      game_loop { seen = gold }
    end
    VBlank::IR::Backends::Reference.new(save: SaveImage.from_sav(save))
                                   .run(built(reader).built.source_program, frames: 3)[:seen]
  end

  # A card with other games' files filling +blocks+ of its blocks, their bytes made from +seed+.
  def crowded_card(blocks:, seed: 3)
    noise = Random.new(seed)
    blocks.times.reduce(Card.formatted) do |card, n|
      Card.with_file(card, "BASCUS-0000#{seed}-#{n}", title: "OTHER #{n}", save: noise.bytes(Card.save_room(1)))
    end
  end

  # Every frame but the game's own file's, and its blocks' directory frames, as it was. A file
  # caught +being_made+ has no directory entry yet, so the blocks no file held may be written too.
  def assert_only_own_file_changed(before, after, being_made: false)
    mine = Card.file(after, NAME)&.blocks.to_a
    theirs = being_made && mine.empty? ? free_blocks(before) : mine
    allowed = mine + theirs.flat_map { |block| (block * Card::FRAMES_A_BLOCK...(block + 1) * Card::FRAMES_A_BLOCK).to_a }
    changed = (0...(Card::SIZE / Card::FRAME)).reject do |frame|
      allowed.include?(frame) || before.byteslice(frame * Card::FRAME, Card::FRAME) == after.byteslice(frame * Card::FRAME, Card::FRAME)
    end

    assert_empty changed, "frames of other files changed"
    Card.files(before).each do |file|
      assert_equal Card.file_bytes(before, file.name), Card.file_bytes(after, file.name) unless file.name == NAME
    end
  end

  # The blocks of +card+ that no file holds, which a file being made is written into before its
  # directory frames.
  def free_blocks(card)
    (1..Card::FILE_BLOCKS).select { |block| Card::FREE_STATES.include?(card.getbyte(block * Card::FRAME)) }
  end

  def assert_directory_checksums(card)
    (0..Card::FILE_BLOCKS).each do |number|
      frame = card.byteslice(number * Card::FRAME, Card::FRAME)
      assert_equal Card.checksum(frame), frame.getbyte(Card::CHECKSUM_AT), "directory frame #{number}"
    end
  end
end
