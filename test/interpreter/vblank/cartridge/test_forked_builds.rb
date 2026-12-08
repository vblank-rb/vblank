# frozen_string_literal: true

require "test_helper"
require "digest"
require "stringio"

# Building a game for two consoles in child processes gives the cartridges, byte for byte, that building
# them one after the other does. It forks, which only the main Ractor may, so it sits with the tests that play
# in a plain process.
class TestForkedBuilds < Minitest::Test
  runs_on_the_main_ractor! # forks, and changes ENV

  def build_for(console)
    VBlank.build("FORKED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      score = var :score, 0
      game_loop do
        score += 1
        clear_screen :blue
        fill_rect 10, 10, 20, 20, :red if score > 3
        wait_vblank
      end
    end
  end

  def digest_for(console) = Digest::SHA1.hexdigest(build_for(console).buffer.to_s)

  def test_two_consoles_built_side_by_side_are_the_bytes_built_one_after_the_other
    consoles = %i[gba gbc]
    in_one_process = consoles.map { |console| digest_for(console) }
    results = VBlank::Cartridge::ForkedBuilds.run(consoles) { |console| digest_for(console) }

    assert_equal consoles, results.map(&:console)
    assert_equal in_one_process, results.map(&:value)
    assert(results.all? { |result| result.error.nil? })
  end

  def test_an_error_in_a_child_is_given_back_with_the_text_it_wrote
    results = VBlank::Cartridge::ForkedBuilds.run(%i[gba gbc]) do |console|
      puts "building #{console}"
      raise ArgumentError, "no #{console}" if console == :gbc

      :built
    end

    assert_equal [:built, nil], results.map(&:value)
    assert_equal "building gba\n", results.first.out
    assert_instance_of ArgumentError, results.last.error
    assert_equal "no gbc", results.last.error.message
  end

  def test_the_setting_turns_it_off
    saved = ENV.fetch("VBLANK_PARALLEL", nil)
    ENV["VBLANK_PARALLEL"] = "0"

    refute_predicate VBlank::Cartridge::ForkedBuilds, :enabled?
  ensure
    ENV["VBLANK_PARALLEL"] = saved
  end
end
