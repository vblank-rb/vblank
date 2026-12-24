# frozen_string_literal: true

require "vblank"

# With no tools on the machine, each emulator must refuse with the reason and the fix.
{ "build/walk.gba" => -> { VBlank::Diagnostics::Emulator.open("build/walk.gba") },
  "build/walk.sfc" => -> { VBlank::Diagnostics::Emulator.open_snes("build/walk.sfc") },
  "build/drift.exe" => -> { VBlank::Diagnostics::Emulator.open_dos("build/drift.exe") },
  "build/walk.gen" => -> { VBlank::Diagnostics::Emulator.load_genesis! },
  "build/walk.exe" => -> { VBlank::Diagnostics::Emulator.load_ps1! } }.each do |cartridge, open|
  begin
    open.call
    abort "#{cartridge} played on a machine with no emulator"
  rescue LoadError => e
    abort "#{cartridge} said no fix:\n#{e.message}" unless e.message.include?("gem pristine vblank")
    puts "#{cartridge} refused, saying:\n#{e.message}"
  end
end
