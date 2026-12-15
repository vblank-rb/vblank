# frozen_string_literal: true

require "test_helper"

# What the family rule protects, in a game whose sprites wear more lists of colours than the
# console's eight sprite palettes (Pan Docs, "LCD Color Palettes": eight sprite palettes of four
# colours). A list borrows one of the eight as a sprite wearing it is placed, and a sprite that
# finds none free may take the slot of a list of its own family: a list no other sprite wears
# (Art#lent_family). That is safe for one reason: a sprite placed later in the same pass that
# still wore the list in that slot would be drawn in the new list's colours, and nothing but
# "no other sprite wears it" says there is none.
#
# So the rule's whole content is two facts, each held below: a list two sprites wear is in no
# family, and a pass in which sprites that share lists stand beside sprites that fade through
# lists of their own draws every one of them in its own colours, with none found short of a slot.
# A way of choosing the slot that does not keep both fails the second.
class TestGBCLentFamilyRule < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  def test_a_list_worn_by_one_sprite_is_in_a_family_and_a_list_two_sprites_wear_is_in_none
    art = GBC::Art.new(lends: true)
    art.note_lists_worn(:fader, [1, 2, 3])
    art.note_lists_worn(:left, [4, 5])
    art.note_lists_worn(:right, [4, 5])
    family = art.lent_family

    assert_equal 1, family.fetch([nil, 1])
    assert_equal family.fetch([nil, 1]), family.fetch([nil, 3])
    refute family.key?([nil, 4]), "a list two sprites wear is in no family"
    refute family.key?([nil, 5])
  end

  def test_a_list_one_sprite_wears_with_another_sprites_leaves_only_its_own_in_the_family
    art = GBC::Art.new(lends: true)
    art.note_lists_worn(:one, [1, 2, 3])
    art.note_lists_worn(:other, [3])

    assert_equal [[nil, 1], [nil, 2]], art.lent_family.keys.sort
  end

  # Two sprites fade through lists of their own while two pairs of sprites wear lists in step,
  # each pair the same list on every pass. Seven lists are in use at the most, and each pass the
  # pairs take lists nothing was placed in on the pass before.
  def self.fading_beside_sharing
    ship = Array.new(64) { |i| ((i % 8) + (i / 8)).even? ? :red : :green }
    VBlank.game("FADING BESIDE SHARING", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: ship, colors: %i[transparent red green]
      tick = var :tick, 0
      faders = (0...2).map do |n|
        lists = (0...12).map do |step|
          colors :"fade#{n}_#{step}", [:transparent, Color.rgb(step, n, 3), Color.rgb(31 - step, n, 4)]
          :"fade#{n}_#{step}"
        end
        [sprite(:"fader#{n}", at: [16 + (n * 16), 16], facing: { ship: :ship }), lists]
      end
      pairs = (0...2).map do |n|
        lists = (0...2).map do |side|
          colors :"pair#{n}_#{side}", [:transparent, Color.rgb(n, 20 + side, 8), Color.rgb(25, side, n)]
          :"pair#{n}_#{side}"
        end
        sharers = Array.new(2) do |m|
          sprite(:"sharer#{n}_#{m}", at: [16 + (m * 16), 48 + (n * 16)], facing: { ship: :ship })
        end
        [sharers, lists]
      end
      game_loop do
        faders.each { |sprite, lists| sprite.draw_with lists, showing: tick % 12 }
        pairs.each { |sprites, lists| sprites.each { |sprite| sprite.draw_with lists, showing: tick % 2 } }
        tick += 1
      end
    end
  end

  def test_sprites_that_share_lists_stand_beside_sprites_that_fade_each_in_its_own_colours
    game_player.run(self.class.fading_beside_sharing.program(console: :gbc), frames: 48)
  end

  def test_no_sprite_there_finds_none_of_the_eight_free
    rom = self.class.fading_beside_sharing.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 48, settle: 10)

    assert_equal result.frames, result.passes
    assert_equal 0, result.lists_missed
  end
end
