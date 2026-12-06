# frozen_string_literal: true

require "test_helper"
require "objspace"

# Ruby 4.0 bug 22460: the check a Ractor makes the first time it reads a constant rewrites an
# Array that shares its buffer with another one, and two Ractors doing so at once crash Ruby.
# Loading the library marks its frozen constants shareable first, with one Ractor running, which
# also leaves each of those Arrays with a buffer of its own (VBlank.share_frozen_constants_before_4_1).
class TestRubyBefore41 < Minitest::Test
  # Whole-process state is read, so this plays on the main Ractor.
  runs_on_the_main_ractor!

  def test_the_switch_is_on_for_ruby_before_4_1_only
    assert_equal(Gem::Version.new(RUBY_VERSION) < Gem::Version.new("4.1.0.dev"), VBlank::RUBY_BEFORE_4_1)
  end

  def test_no_array_in_a_frozen_library_constant_shares_its_buffer_on_ruby_before_4_1
    shared = VBlank::RUBY_BEFORE_4_1 ? shared_buffer_arrays_in_constants(VBlank, {}.compare_by_identity, []) : []

    assert_empty shared, "Arrays still sharing a buffer, which two Ractors reading at once crash on Ruby 4.0: #{shared.first(5)}"
  end

  private

  # The names of constants, in modules the library defines, whose frozen value holds an Array that shares a buffer.
  def shared_buffer_arrays_in_constants(mod, seen, found)
    return found if seen.key?(mod)

    seen[mod] = true
    mod.constants(false).each do |name|
      next if mod.autoload?(name)

      value = mod.const_get(name, false)
      if value.is_a?(Module)
        shared_buffer_arrays_in_constants(value, seen, found) if value.name&.start_with?("VBlank")
      elsif value.frozen? && shares_a_buffer_inside?(value, {}.compare_by_identity)
        found << "#{mod.name}::#{name}"
      end
    end
    found
  end

  def shares_a_buffer_inside?(value, seen)
    return false if seen.key?(value)

    seen[value] = true
    case value
    when Array then ObjectSpace.dump(value).include?('"shared":true') || value.any? { |each| shares_a_buffer_inside?(each, seen) }
    when Hash then value.any? { |key, each| shares_a_buffer_inside?(key, seen) || shares_a_buffer_inside?(each, seen) }
    else false
    end
  end
end
