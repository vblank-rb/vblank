# frozen_string_literal: true

require "test_helper"

# A flat build (`variants: { dos: :flat }`) whose code is more than the 64K one real-mode segment holds. The
# routines that read a table kept in the code (the sines a turn looks up, the colours a fade walks) must address it
# with 32 bits then, as the rest of the code does.
class TestDOSFlatCode < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # Eight by six, no two rows or columns alike, so a turn the wrong way or a pixel off shows.
  ARROW = Array.new(48) do |i|
    column = i % 8
    row = i / 8
    next :red if row.zero?
    next :green if column.zero?

    column == row + 1 ? :white : :blue
  end.freeze

  # Enough one-line statements that what follows them in the image starts past 64K: three times 64
  # times 64 of them. A walk of more rounds than the compiler writes out is a loop the game runs,
  # which holds its line once, so these are walks inside walks, each short enough to be written out.
  PADDING_BLOCKS = 3
  PADDING_ROUNDS = VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT

  private def program_of(variant:, padded:, fading:)
    VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: variant }) do
      screen :bitmap
      image :arrow, width: 8, height: 6, data: ARROW
      clear_screen :gray
      sum = var :sum, 0
      arrow = sprite :arrow, at: [100, 80], over_picture: true
      arrow.face_angle 90
      game_loop do
        if padded
          PADDING_BLOCKS.times { PADDING_ROUNDS.times { |row| PADDING_ROUNDS.times { |i| sum += (row * PADDING_ROUNDS) + i } } }
        end
        fade :black, 40 if fading
      end
    end.program(console: :dos)
  end

  def test_the_code_of_the_game_passes_64k
    exe = DOS.new.build(program_of(variant: :flat, padded: true, fading: true))

    assert_operator exe.built.labels.fetch("rt_sines"), :>, 64 * 1024, "the sines are laid after the game's code"
    assert_operator exe.built.labels.fetch("rt_palette"), :>, 64 * 1024, "the palette is laid after the game's code"
  end

  # Held to the interpreter on every pass by the checked run, and read back: a picture eight pixels across stands eight
  # rows high a quarter turn on.
  def test_a_turn_reads_its_sines_past_64k
    run = DOS::CheckedRun.new.run(program_of(variant: :flat, padded: true, fading: false), frames: 4)

    on_its_side = (70..100).select { |y| (90..120).any? { |x| run.screen.pixel(x, y) != VBlank::Graphics::Color.resolve(:gray) } }
    assert_equal 8, on_its_side.size
  end

  # The keyboard's and the timer's handlers sit after the game's code, so past 64K here: their gates in the interrupt
  # table hold a 32-bit offset, and a button held is seen (a gate cut to 16 bits would fault on the first key).
  def test_the_keyboard_and_timer_handlers_past_64k_serve_their_interrupts
    program = VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: :flat }) do
      screen :bitmap
      clear_screen :gray
      sum = var :sum, 0
      moved = var :moved, 0
      game_loop do
        PADDING_BLOCKS.times { PADDING_ROUNDS.times { |row| PADDING_ROUNDS.times { |i| sum += (row * PADDING_ROUNDS) + i } } }
        moved += 1 if held(:right)
      end
    end.program(console: :dos)
    exe = DOS.new.build(program)
    labels = exe.built.labels
    %w[rt_keyboard rt_timer].each { |name| assert_operator labels.fetch(name), :>, 64 * 1024, "#{name} is laid past 64K" }

    run = DOS::CheckedRun.new.hold(:right).run(program, frames: 5)

    assert_operator run[:moved], :>=, 3, "the held button was seen through the keyboard's handler"
  end

  def test_a_fade_reads_its_colours_past_64k
    run = DOS::CheckedRun.new.run(program_of(variant: :flat, padded: true, fading: true), frames: 4)

    assert_operator run.screen.pixel(0, 0), :!=, VBlank::Graphics::Color.resolve(:gray), "the gray has begun to go dark"
  end
end
