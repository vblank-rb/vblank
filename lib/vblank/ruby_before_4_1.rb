# frozen_string_literal: true

module VBlank
  # Is this Ruby older than 4.1? Every workaround for a Ruby 4.0 bug sits behind this one constant,
  # so removing them all, once 4.1 is the oldest Ruby VBlank asks for, is one search for its name.
  # Under 4.1 and later the code behind it does not run.
  RUBY_BEFORE_4_1 = Gem::Version.new(RUBY_VERSION) < Gem::Version.new("4.1.0.dev")

  # Mark every frozen constant of the library shareable once, while only the main Ractor is running.
  #
  # ### Why
  # Ruby 4.0 has a bug (https://bugs.ruby-lang.org/issues/22460, fixed on master by 0d83a93): when a
  # Ractor reads a constant for the first time, Ruby checks the value is shareable, and that check
  # rewrites each Array it walks that shares its buffer with another Array. A literal such as
  # `%i[a b c d e f]` is one. Two Ractors making that check on the same constant at once make one of
  # them read freed memory, and Ruby stops with a segmentation fault.
  #
  # Asking `Ractor.shareable?` here, before any other Ractor exists, does the rewrite once, with
  # nobody else looking, and leaves the value marked so that a later read does not walk it again.
  # Only a value already frozen is asked, so nothing is frozen that a build still changes.
  def self.share_frozen_constants_before_4_1
    return unless RUBY_BEFORE_4_1

    walk = lambda do |mod, seen|
      next if seen.key?(mod)

      seen[mod] = true
      mod.constants(false).each do |name|
        next if mod.autoload?(name)

        value = mod.const_get(name, false)
        if value.is_a?(Module)
          walk.call(value, seen) if value.name&.start_with?("VBlank")
        elsif value.frozen?
          Ractor.shareable?(value)
        end
      end
    end
    walk.call(VBlank, {}.compare_by_identity)
  end
end
