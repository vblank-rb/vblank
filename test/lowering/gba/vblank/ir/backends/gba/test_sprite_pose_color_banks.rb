# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "differential"

# A sprite whose poses each use 15 colours or fewer, but more between them, on the Advance's
# cartridge. The console lets each sprite table entry name its own bank of 16 colours (GBATEK, "LCD
# OBJ - OAM Attributes": attribute 2, bits 12-15), so where the sprites do not fit in sprite memory
# such a sprite is stored half a byte a pixel, each pose naming the bank of its own colours.
class TestSpritePoseColorBanks < Minitest::Test
  include CompiledProgram
  include Differential

  SPRITE_MEMORY = 32 * 1024

  # Fifteen colours of their own for each of +kind+'s pictures, none shared between kinds.
  def inks(kind, count = 15)
    (1..count).map do |i|
      channels = [i * 2, 2 + (kind / 3), 3 + (kind % 3)]
      VBlank::Graphics::Color.rgb(*channels.rotate(kind % 3))
    end
  end

  # A square of +side+ drawn in +colors+: slanted stripes, with +number+ written along the top row
  # in two of them.
  def art(number, colors, side = 64)
    (0...side).flat_map do |y|
      (0...side).map do |x|
        next colors[(number >> (x % 8)) & 1] if y.zero?

        colors[((x * 5) + (y * 3)) % colors.size]
      end
    end
  end

  # The poses of the walking sprites: two steps of each of three kinds.
  WALKER_PICTURES = %i[k0_s0 k0_s1 k1_s0 k1_s1 k2_s0 k2_s1].freeze

  # Each walker pose in order, the last one :k0_s1 turned round.
  WALKER_POSES = [*WALKER_PICTURES, :turned].freeze

  def declare_walker_pictures(game)
    WALKER_PICTURES.each_with_index do |name, n|
      game.image name, width: 64, height: 64, data: art(n, inks(n / 2))
    end
  end

  # +fillers+ still pictures of 15 colours each, one sprite each, along the bottom of the screen.
  def declare_fillers(game, fillers)
    fillers.times do |n|
      game.image :"filler_#{n}", width: 64, height: 64, data: art(100 + n, inks(5))
      game.sprite :"filler_#{n}", at: [n * 12, 90]
    end
  end

  # Two walkers on different poses at once, both stepping through all of them, two small birds of
  # two kinds each, and +fillers+ still pictures.
  private def walking_screen(fillers: 13)
    t = self
    compiled_program do
      screen :tiled
      t.declare_walker_pictures(self)
      t.declare_bird_pictures(self)
      poses = { k0_s0: :k0_s0, k0_s1: :k0_s1, k1_s0: :k1_s0, k1_s1: :k1_s1, k2_s0: :k2_s0, k2_s1: :k2_s1,
                turned: mirror(:k0_s1) }
      a = sprite :walker_a, at: [8, 4], facing: poses
      b = sprite :walker_b, at: [88, 4], facing: poses
      robin = sprite :robin, at: [170, 8], facing: { k3: :robin_0, k4: :robin_1 }
      crow = sprite :crow, at: [200, 40], facing: { k6: :crow_0, k7: :crow_1 }
      t.declare_fillers(self, fillers)
      names = WALKER_POSES
      step = 0
      bird = 0
      game_loop do
        step = step == 6 ? 0 : step + 1
        other = step > 3 ? step - 4 : step + 3
        bird = 1 - bird
        a.face names, showing: step
        b.face names, showing: other
        robin.face %i[k3 k4], showing: bird
        crow.face %i[k6 k7], showing: 1 - bird
      end
    end
  end

  # The robin's two pictures are one shape in two kinds' colors: half a byte a pixel they hold the
  # same numbers, and differ only in the bank.
  def declare_bird_pictures(game)
    { robin: [3, 4], crow: [6, 7] }.each do |bird, kinds|
      kinds.each_with_index do |kind, n|
        game.image :"#{bird}_#{n}", width: 16, height: 16, data: art(bird == :robin ? 0 : n, inks(kind), 16)
      end
    end
  end

  private def sprite_memory(program)
    backend = GBA.new
    backend.lower(program)
    backend.build_record(program).video_memory.sprites
  end

  def test_sprites_that_do_not_fit_are_stored_with_a_bank_for_each_pose
    sprites = sprite_memory(walking_screen)

    assert_equal 0, sprites.big, "every sprite is stored half a byte a pixel"
    assert_operator sprites.used, :<=, SPRITE_MEMORY
  end

  def test_every_pose_is_drawn_as_the_interpreter_draws_it
    assert_backends_agree(walking_screen, frames: (1..8).to_a, name: "BANKS")
  end

  # The running cartridge tells poses apart by the tiles a row draws, so the robin's two pictures
  # must not be stored as one though they hold the same numbers.
  def test_the_cartridge_tells_two_poses_of_one_shape_in_different_colors_apart
    rom = assemble_rom(walking_screen, name: "ROBIN")
    shown = (3..6).filter_map do |frames|
      assert_emulator_loads_rom(rom, frames: frames).sprites(:robin).first&.picture
    end

    assert_equal %i[robin_0 robin_1], shown.uniq.sort
  end

  # What fits today is built as it was: the pose table costs instructions every frame.
  def test_sprites_that_fit_are_stored_as_they_were
    sprites = sprite_memory(walking_screen(fillers: 0))

    assert_equal 4, sprites.big, "the walkers and the birds keep one list of colors each"
  end

  # The pictures of one scene's walkers, one of 15 colours and then eight of 8, each a list of
  # its own: +kind+ counts the lists from where the scene's begin.
  def declare_scene_walker_pictures(game, scene, kind)
    (0..8).map do |n|
      name = :"#{scene}_#{n}"
      game.image name, width: 64, height: 64, data: art(n, inks(kind + n, n.zero? ? 15 : 8))
      name
    end
  end

  # Two scenes, each with two walkers on different poses of its own pictures, and 14 still pictures
  # in every scene. Each scene's lists of colors fit in the banks, and the two scenes' together do
  # not, so each scene needs a table of its own.
  private def two_scene_screen
    t = self
    compiled_program do
      screen :tiled
      walks = { one: 10, two: 30 }.to_h { |scene, kind| [scene, t.declare_scene_walker_pictures(self, scene, kind)] }
      t.declare_fillers(self, 14)
      first, *rest = walks[:one]
      scene(:one) do
        2.times { |k| sprite :"one_#{k}", at: [8 + (k * 80), 4], frames: [first, *rest.rotate(k)], rate: 1 }
      end
      opener, *others = walks[:two]
      scene(:two) do
        2.times { |k| sprite :"two_#{k}", at: [8 + (k * 80), 4], frames: [opener, *others.rotate(k)], rate: 1 }
      end
      state = 0
      tick = 0
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 8
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
  end

  def test_scenes_whose_lists_do_not_fit_one_table_together_each_draw_from_their_own
    assert_backends_agree(two_scene_screen, frames: (1..10).to_a, name: "SCENES")
  end

  # A picture of +side+ for each of +count+ lists of 8 colours. The lists are every third kind from
  # +kind+, a multiple of 3, so no color is in two of them and no two fit in one bank.
  def declare_listed_pictures(game, name, count:, kind:, side:)
    (0...count).map do |n|
      picture = :"#{name}_#{n}"
      game.image picture, width: side, height: side, data: art(n, inks(kind + (n * 3), 8), side)
      picture
    end
  end

  # Fourteen kinds of eight colours each. No two fit in one bank, so the fourteen take fourteen
  # banks, and there are not that many left once the walkers have theirs. The walkers are still
  # stored the small way, and the moth is stored as it was.
  def test_a_sprite_with_more_sets_of_colors_than_there_are_banks_keeps_one_list
    t = self
    program = compiled_program do
      screen :tiled
      t.declare_walker_pictures(self)
      kinds = t.declare_listed_pictures(self, :moth, count: 14, kind: 48, side: 8)
      poses = WALKER_PICTURES.to_h { |name| [name, name] }
      sprite :walker_a, at: [8, 4], facing: poses
      sprite :walker_b, at: [88, 4], facing: poses
      sprite :moth, at: [200, 8], frames: kinds, rate: 1
      t.declare_fillers(self, 13)
      game_loop {}
    end

    sprites = sprite_memory(program)

    assert_equal 1, sprites.big, "only the moth keeps one list of colors"
    assert_backends_agree(program, frames: [1, 5], name: "MOTH")
  end

  # Six lists for the two walkers and ten for a small moth: the banks hold one or the other, not
  # both, and the walkers give back far more memory.
  private def walkers_and_moth_screen(moth_first:)
    t = self
    compiled_program do
      screen :tiled
      walks = t.declare_listed_pictures(self, :walk, count: 6, kind: 30, side: 64)
      kinds = t.declare_listed_pictures(self, :moth, count: 10, kind: 48, side: 8)
      sprite :moth, at: [200, 8], frames: kinds, rate: 1 if moth_first
      sprite :walker_a, at: [8, 4], frames: walks, rate: 1
      sprite :walker_b, at: [88, 4], frames: walks.rotate(1), rate: 1
      sprite :moth, at: [200, 8], frames: kinds, rate: 1 unless moth_first
      t.declare_fillers(self, 13)
      game_loop {}
    end
  end

  def test_the_banks_go_to_the_sprites_that_give_back_the_most_memory_in_either_order
    [false, true].each do |moth_first|
      screen = walkers_and_moth_screen(moth_first: moth_first)
      assert_equal 1, sprite_memory(screen).big, "only the moth keeps one list of colors"
      assert_backends_agree(screen, frames: [1, 5], name: "ORDER")
    end
  end
end
