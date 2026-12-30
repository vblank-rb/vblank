# frozen_string_literal: true

require_relative "lib/ruby_genesis_emulator/version"

Gem::Specification.new do |spec|
  spec.name        = "ruby-genesis-emulator"
  spec.version     = RubyGenesisEmulator::VERSION
  spec.authors     = ["James Cook"]
  spec.summary     = "Headless Genesis Plus GX binding for Sega Genesis dev/test verification"
  spec.description = <<~DESC
    A lean, headless Sega Genesis: Genesis Plus GX, built as a libretro core with a small patch that
    hands over the console's memories, played through a small C extension that works in any
    Ractor. Play a cartridge a frame at a time and read back its picture, work RAM, video RAM,
    colour memory, scroll memory and registers. VBlank uses it to check the cartridges it builds;
    building one needs none of this.
  DESC
  spec.homepage    = "https://github.com/vblank-rb/vblank"
  spec.license     = "MIT" # our binding code; Genesis Plus GX is built separately, and bars commercial use
  spec.required_ruby_version = ">= 4.0"

  spec.files = Dir["lib/**/*.rb", "ext/ruby_genesis_emulator_ext/*.{c,h,rb}",
                   "ext/ruby_genesis_emulator_ext/Rakefile", "core/*.patch",
                   "Rakefile", "README.md"]
  # lib only: RubyGems puts the extension it builds on the load path itself (ruby-gba-emulator's
  # gemspec says why the source directory must not be).
  spec.require_paths = ["lib"]
  # For a Ruby that Microsoft's compiler built (mswin), a Rakefile builds the extension
  # (ruby-gba-emulator's gemspec says why).
  builder = RUBY_PLATFORM.include?("mswin") ? "Rakefile" : "extconf.rb"
  spec.extensions = ["ext/ruby_genesis_emulator_ext/#{builder}"]
  # RubyGems runs that Rakefile with rake, which a bundle has only when a gem asks for it.
  spec.add_dependency "rake", "~> 13.0" if RUBY_PLATFORM.include?("mswin")
  spec.metadata["rubygems_mfa_required"] = "true"
end
