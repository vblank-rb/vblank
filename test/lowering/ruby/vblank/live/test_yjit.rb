# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# A game played as Ruby in this process plays with YJIT (Live.turn_on_yjit), as `vblank run` plays
# it, wherever the process was started: the shell check and a film of a shell turn it on in a Ruby
# started without it, as a port's rake task or film script starts one. Each is played in a Ruby of
# its own, started with YJIT off, which reports whether YJIT was on once the play was over.
class TestYJIT < Minitest::Test
  # Every test starts a Ruby of its own, which hangs inside a Ractor.
  runs_on_the_main_ractor!

  # A port of the made-up original, small enough to declare here: its colours from the copy.
  PORT = <<~RUBY
    require "vblank/testing"
    require "vblank/testing/in_ractors"
    require "vblank/live"
    require "made_up_original"
    extend MadeUpOriginal
    from = original(Dir.mktmpdir)
    GAME = VBlank.game("MADE UP", consoles: %i[gba]) do
      puts "built with yjit \#{RubyVM::YJIT.enabled?}"
      data_pack(from: from, version: "1") { |slots| slots.colors :palette, at: MadeUpOriginal::PALETTE_AT, count: 16 }
      game_loop { wait_vblank }
    end
  RUBY

  # +play+, Ruby run after PORT, in a Ruby started with YJIT off and +env+ set: whether YJIT was on
  # after it.
  private def yjit_after(play, env: {}) = said_by(play, env)[/^yjit (\w+)$/, 1]

  # The same: whether YJIT was on in each round of each build it made in this process.
  private def yjit_as_built(play) = said_by(play, {}).scan(/^built with yjit (\w+)$/).flatten.uniq

  private def said_by(play, env)
    Dir.mktmpdir do |folder|
      script = File.join(folder, "play.rb")
      File.write(script, "#{PORT}\n#{play}\nputs \"yjit \#{RubyVM::YJIT.enabled?}\"\n")
      out, err, status = Open3.capture3({ "RUBY_YJIT_ENABLE" => nil, **env }, Gem.ruby, "--disable-yjit",
                                        "-I", VBlank.root.join("lib").to_s, "-I", VBlank.root.join("test").to_s, script)
      assert status.success?, "the play failed: #{err}"
      out
    end
  end

  private def skip_without_yjit = (skip_for_machine("this Ruby is built without YJIT") unless defined?(RubyVM::YJIT))

  # A play wants a method compiled after few calls and a build after many, and YJIT's number cannot
  # change once it is on. So the shell is built before YJIT is turned on for its play.
  def test_the_shell_is_built_before_yjit_is_on
    skip_without_yjit

    assert_equal %w[false], yjit_as_built("VBlank::Diagnostics::FilmShell.new(GAME).open(from: :game).close")
    assert_equal %w[false], yjit_as_built("VBlank::Live::ShellCheck.new(GAME, say: ->(_line) {}).run")
  end

  # What each setting of a person leaves the play with. RUBY_YJIT_ENABLE=0 is the person asking for
  # none, to measure the play without it. RUBYOPT is how a build is told to have none
  # (Cartridge::BuildYJIT), and the play has YJIT all the same.
  YJIT_BY_SETTING = {
    {} => "true",
    { "RUBY_YJIT_ENABLE" => "1" } => "true",
    { "RUBYOPT" => "--disable-yjit" } => "true",
    { "RUBYOPT" => "--disable=jit" } => "true",
    { "RUBY_YJIT_ENABLE" => "0" } => "false"
  }.freeze

  def test_a_shell_check_has_yjit_unless_its_own_setting_says_not
    skip_without_yjit

    assert_equal YJIT_BY_SETTING, yjit_by_setting("VBlank::Live::ShellCheck.new(GAME, say: ->(_line) {}).run")
  end

  def test_a_film_of_a_shell_has_yjit_unless_its_own_setting_says_not
    skip_without_yjit

    assert_equal YJIT_BY_SETTING, yjit_by_setting("VBlank::Diagnostics::FilmShell.new(GAME).open(from: :game).close")
  end

  # Bundler hands its own words on in RUBYOPT, which the play needs, so a setting's go after them.
  private def yjit_by_setting(play)
    YJIT_BY_SETTING.keys.to_h do |env|
      with_bundler = env.to_h { |name, words| [name, name == "RUBYOPT" ? "#{ENV.fetch('RUBYOPT', nil)} #{words}" : words] }
      [env, yjit_after(play, env: with_bundler)]
    end
  end
end
