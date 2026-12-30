# frozen_string_literal: true

require_relative "lib/ruby_gba_emulator/version"

Gem::Specification.new do |spec|
  spec.name        = "ruby-gba-emulator"
  spec.version     = RubyGBAEmulator::VERSION
  spec.authors     = ["James Cook"]
  spec.summary     = "Headless libmgba binding for GBA dev/test verification"
  spec.description  = <<~DESC
    A lean, headless binding to libmgba's mCore: boot a GBA ROM and step it one
    frame at a time, reading back video, audio, and memory as plain Ruby data.
    No SDL2 or Tk. VBlank uses it to verify and profile the cartridges it
    builds; building one needs none of this.
  DESC
  spec.homepage    = "https://github.com/vblank-rb/vblank"
  spec.license     = "MIT" # our binding code; libmgba is linked separately (MPL-2.0)
  spec.required_ruby_version = ">= 4.0"

  spec.files = Dir[
    "lib/**/*.rb",
    "ext/ruby_gba_emulator_ext/*.{c,h,rb}", "ext/ruby_gba_emulator_ext/Rakefile",
    "README.md"
  ]

  # lib ONLY. The source ext/ directory is deliberately not a require path: RubyGems puts the
  # extension it BUILDS on the load path itself, in a directory named for the Ruby ABI, and
  # listing the source directory here would put a hand-compiled library ahead of it. That is
  # not hypothetical — it is what made installing this gem buy nothing, because `rake compile`
  # left a binary in the source tree and that one always won.
  spec.require_paths = ["lib"]
  # A Ruby that Microsoft's compiler built (mswin) makes with nmake, which is on PATH only in a
  # shell set up for it, and after an extconf.rb RubyGems runs make itself. For such a Ruby the
  # Rakefile beside the extconf.rb builds the extension (lib/ruby_gba_emulator/msvc.rb says how).
  builder = RUBY_PLATFORM.include?("mswin") ? "Rakefile" : "extconf.rb"
  spec.extensions    = ["ext/ruby_gba_emulator_ext/#{builder}"]
  # RubyGems runs that Rakefile with rake, which a bundle has only when a gem asks for it.
  spec.add_dependency "rake", "~> 13.0" if RUBY_PLATFORM.include?("mswin")

  # Runtime dependency is libmgba, a native library found at build time by
  # extconf.rb (Homebrew, pkg-config, or MGBA_DIR) — not a RubyGem.
  spec.metadata["rubygems_mfa_required"] = "true"
end
