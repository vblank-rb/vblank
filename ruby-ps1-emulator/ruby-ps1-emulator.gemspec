# frozen_string_literal: true

require_relative "lib/ruby_ps1_emulator/version"

Gem::Specification.new do |spec|
  spec.name        = "ruby-ps1-emulator"
  spec.version     = RubyPS1Emulator::VERSION
  spec.authors     = ["James Cook"]
  spec.summary     = "Headless Beetle PSX binding for PlayStation dev/test verification"
  spec.description = <<~DESC
    A lean, headless PlayStation: Beetle PSX, built as a libretro core with a small patch that hands
    over the console's memories, played through a small C extension that works in any Ractor. Play
    a PS-X EXE a frame at a time and read back main RAM, video RAM and the picture shown in it, the
    graphics chip's settings and the processor's registers. VBlank uses it to check the programs it
    builds; building one needs none of this.
  DESC
  spec.homepage    = "https://github.com/vblank-rb/vblank"
  spec.license     = "MIT" # our binding code; Beetle PSX is built separately, under GPL-2.0
  spec.required_ruby_version = ">= 4.0"

  spec.files = Dir["lib/**/*.rb", "ext/ruby_ps1_emulator_ext/*.{c,h,rb}",
                   "ext/ruby_ps1_emulator_ext/Rakefile", "core/*.patch", "core/LICENSE.md",
                   "Rakefile", "README.md"]
  # lib only: RubyGems puts the extension it builds on the load path itself (ruby-gba-emulator's
  # gemspec says why the source directory must not be).
  spec.require_paths = ["lib"]
  # For a Ruby that Microsoft's compiler built (mswin), a Rakefile builds the extension
  # (ruby-gba-emulator's gemspec says why).
  builder = RUBY_PLATFORM.include?("mswin") ? "Rakefile" : "extconf.rb"
  spec.extensions = ["ext/ruby_ps1_emulator_ext/#{builder}"]
  # RubyGems runs that Rakefile with rake, which a bundle has only when a gem asks for it.
  spec.add_dependency "rake", "~> 13.0" if RUBY_PLATFORM.include?("mswin")
  spec.metadata["rubygems_mfa_required"] = "true"
end
