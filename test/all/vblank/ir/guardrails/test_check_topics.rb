# frozen_string_literal: true

require "test_helper"

# The docs group their errors page by topic, so every guardrail check declares the one it
# belongs to, from the list in Guardrails::TOPICS.
#
# Many checks are on no default list, since the compiler or the builder raises them itself, so
# they are found from the modules that hold them rather than from any list.
class TestCheckTopics < Minitest::Test
  Guardrails = VBlank::IR::Guardrails

  def test_every_check_declares_a_topic
    missing = self.class.check_classes.reject { |check| check.const_defined?(:TOPIC, false) }

    assert_empty missing.map(&:name),
                 "give each of these a TOPIC on the line after PLAIN_NAME, one of the keys of Guardrails::TOPICS " \
                 "(lib/vblank/ir/guardrails/topics.rb)"
  end

  def test_every_topic_is_on_the_list
    unknown = with_topic.reject { |check| Guardrails::TOPICS.key?(check::TOPIC) }

    assert_empty unknown.map { |check| "#{check.name}: #{check::TOPIC.inspect}" },
                 "use a key of Guardrails::TOPICS, or add the new topic to lib/vblank/ir/guardrails/topics.rb"
  end

  def test_every_topic_has_a_check
    empty = Guardrails::TOPICS.keys - with_topic.map { |check| check::TOPIC }

    assert_empty empty, "a topic with no check is a heading with nothing under it: remove it from TOPICS"
  end

  # The tests above pass on an empty list, so these hold the finder to what it must see.
  def test_finds_checks_that_no_default_list_holds
    found = self.class.check_classes

    assert_includes found, Guardrails::Checks::DroppedFrameSync, "a check the compiler raises was not found"
    assert_includes found, VBlank::Effects::Packs::ScreenFade::NeedsGameLoop, "a check in a pack was not found"
  end

  def test_finds_every_library_check_on_the_default_list
    library = VBlank.root.join("lib").to_s
    on_the_list = Guardrails.default_checks.map(&:class).select do |check|
      Object.const_source_location(check.name).first.start_with?(library)
    end

    assert_empty (on_the_list - self.class.check_classes).map(&:name),
                 "the finder misses these checks: look for them where they are declared"
  end

  # Every check class the library has: each class under Guardrails::Checks and the effect packs
  # that declares a NAME and a PLAIN_NAME of its own.
  def self.check_classes
    [Guardrails::Checks, VBlank::Effects::Packs].flat_map { |root| checks_under(root) }
  end

  def self.checks_under(scope)
    scope.constants(false).flat_map do |name|
      inner = scope.const_get(name, false)
      # A constant can point at a module somewhere else, which this must not walk into.
      next [] unless inner.is_a?(Module) && inner.name == "#{scope.name}::#{name}"

      check = inner.is_a?(Class) && inner.const_defined?(:NAME, false) && inner.const_defined?(:PLAIN_NAME, false)
      (check ? [inner] : []) + checks_under(inner)
    end
  end

  private def with_topic = self.class.check_classes.select { |check| check.const_defined?(:TOPIC, false) }
end
