# frozen_string_literal: true

require "test_helper"

# A game with a camera asks which of its scenes paint. It walks the program once for all of them,
# so a game of more scenes does not walk it more often.
class TestTiledCameraWalks < Minitest::Test
  def test_more_scenes_do_not_walk_the_program_more_often
    assert_equal walks_to_finalize(scenes: 2), walks_to_finalize(scenes: 8)
  end

  private def walks_to_finalize(scenes:)
    builder = Builder.new
    names = Array.new(scenes) { |i| :"room#{i}" }
    builder.instance_eval do
      screen :tiled
      state = var :state, 0
      names.each { |name| scene(name) { camera 1, 2 } }
      game_loop { call names.each_with_index.to_h { |name, i| [i, name] }, number: state }
    end
    walks_during(builder.program) { builder.finalize_program }
  end

  # How often the whole program is walked while the block runs.
  private def walks_during(program)
    walks = 0
    program.define_singleton_method(:walk) do |&block|
      walks += 1
      super(&block)
    end
    yield
    walks
  end
end
