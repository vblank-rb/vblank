require_relative "lib/vblank/version"

Gem::Specification.new do |spec|
  spec.name          = "vblank"
  spec.version       = VBlank::VERSION
  spec.authors       = ["James Cook"]
  spec.email         = ["jcook.rubyist@gmail.com"]

  spec.summary       = "Ruby DSL for building GBA ROMs"
  spec.description   = "A Ruby DSL that generates valid Game Boy Advance ROM files"
  spec.homepage      = "https://github.com/vblank-rb/vblank"
  spec.metadata["documentation_uri"] = "https://vblank.app/docs/"
  # MIT, but for ruby-snes-emulator/core/bsnes-vblank-probe.patch, a change to bsnes and so under
  # bsnes's licence, and ruby-dos-emulator/core/dosbox-vblank-probe.patch, a change to DOSBox and so
  # under DOSBox's, ruby-genesis-emulator/core/gpgx-vblank-probe.patch, a change to Genesis Plus GX
  # and so under its licence (non-commercial, which is no SPDX name), and
  # ruby-ps1-emulator/core/beetle-vblank-probe.patch, a change to Beetle PSX and so under its GPL
  # version 2 (each folder's core/LICENSE.md says more).
  spec.licenses      = ["MIT", "GPL-3.0-or-later", "GPL-2.0-or-later", "GPL-2.0-only",
                        "LicenseRef-Genesis-Plus-GX-non-commercial"]

  # compile_flags.txt is written for an editor on the machine it names folders on (see
  # Native::Zig), so it is no part of the gem.
  #
  # The Advance's, the Super Nintendo's, DOS's, the Genesis's and the PlayStation's emulators are folders of this gem, not gems of their
  # own: their source goes in, and ext/vblank/Rakefile builds them when the gem is installed.
  spec.files         = Dir.glob("{lib,test,bin}/**/*").select { |f| File.file?(f) && !File.basename(f).start_with?("compile_flags.txt") } +
                       Dir.glob("ext/vblank/*") +
                       Dir.glob("ruby-gba-emulator/lib/**/*.rb") +
                       Dir.glob("ruby-gba-emulator/ext/ruby_gba_emulator_ext/*.{c,h,rb}") +
                       Dir.glob("ruby-snes-emulator/lib/**/*.rb") +
                       Dir.glob("ruby-snes-emulator/ext/ruby_snes_emulator_ext/*.{c,h,rb}") +
                       Dir.glob("ruby-snes-emulator/core/*.{patch,md}") +
                       Dir.glob("ruby-dos-emulator/lib/**/*.rb") +
                       Dir.glob("ruby-dos-emulator/ext/ruby_dos_emulator_ext/*.{c,h,rb}") +
                       Dir.glob("ruby-dos-emulator/core/*.{patch,md}") +
                       Dir.glob("ruby-genesis-emulator/lib/**/*.rb") +
                       Dir.glob("ruby-genesis-emulator/ext/ruby_genesis_emulator_ext/*.{c,h,rb}") +
                       Dir.glob("ruby-genesis-emulator/core/*.{patch,md}") +
                       Dir.glob("ruby-ps1-emulator/lib/**/*.rb") +
                       Dir.glob("ruby-ps1-emulator/ext/ruby_ps1_emulator_ext/*.{c,h,rb}") +
                       Dir.glob("ruby-ps1-emulator/core/*.{patch,md}") +
                       # The pages a game author reads in the installed gem (`bundle show vblank`):
                       # the plain Ruby guide, the guides, the DSL map and its pages.
                       %w[PLAIN_RUBY.md .claude/rules/dsl-reference.md] + Dir.glob(".claude/dsl/*.md") +
                       Dir.glob("guides/*.md") +
                       # The worked examples those pages cite, with the art and sound they load, and
                       # no cartridge or save that a build left beside them.
                       Dir.glob("examples/**/*.{rb,md,png,csv,wav,aseprite}") +
                       %w[vblank.gemspec Rakefile LICENSE.md .rdoc_options]
  spec.bindir        = "bin"
  spec.executables   = ["vblank"]
  spec.require_paths = ["lib"]
  spec.extensions    = ["ext/vblank/Rakefile"]
  # ".a" lets a 4.1 preview in: RubyGems orders 4.1.0.preview2 before 4.1.0.
  spec.required_ruby_version = ">= 4.1.0.a"

  # `vblank run` reaches SDL3 through Fiddle. It comes with Ruby, but a game's bundle can load only
  # what a gem names.
  spec.add_dependency "fiddle"
  # The plain Ruby compiler walks Prism's trees and copies their nodes, so it is held to the series
  # it is tested on, the one Ruby 4.0 ships. Gemfile.lock is not committed, so this range is all a
  # fresh install goes by.
  spec.add_dependency "prism", "~> 2.1"
  # Runs ext/vblank/Rakefile when the gem is installed.
  spec.add_dependency "rake", "~> 13.0"
  spec.add_dependency "thor", "~> 1.3"

  spec.add_development_dependency "minitest", "~> 6.0"
  spec.add_development_dependency "rubocop", "~> 1.81"
  spec.add_development_dependency "rubocop-performance", "~> 1.26"
  spec.add_development_dependency "simplecov", "~> 0.22"
end
