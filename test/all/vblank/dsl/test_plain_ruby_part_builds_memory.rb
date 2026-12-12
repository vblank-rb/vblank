# frozen_string_literal: true

require "test_helper"
require "weakref"

# Which build each part was made in is kept per part, and a part that nothing else holds is let go.
# The table must not keep the builder, which reaches the parts it made: the part would then never be
# let go, and each build in a process would stay in memory with its program and parse trees.
class TestPlainRubyPartBuildsMemory < Minitest::Test
  runs_on_the_main_ractor! # WeakRef keeps a table of its own for the whole process

  Holder = Struct.new(:build)

  # A builder and a part that reach each other, the part noted as made in that build. Nothing
  # outside holds either once this returns, and the builder is handed back as a weak reference only.
  private def noted_build_and_part
    builder = VBlank::Builder.new
    part = Holder.new(builder)
    builder.instance_variable_uses.note_object_made(part)
    VBlank::DSL::PlainRuby::InstanceVariables.note_part_made_by(part, builder)
    WeakRef.new(builder)
  end

  def test_a_build_noted_for_a_part_is_let_go_with_the_part
    builder_ref = noted_build_and_part
    VBlank::Builder::Session.end_standing # a builder made by hand is the thread's game until then
    3.times { GC.start }
    refute_predicate builder_ref, :weakref_alive?, "the table of builds by part kept a builder alive"
  end
end
