#!/usr/bin/env ruby
# frozen_string_literal: true

# Writes the tables of PC keyboard keys a DOS program can be pressed, from the two files of the DOS
# core (ruby-dos-emulator/lib/ruby_dos_emulator/core_build.rb names the commits):
#
#   libretro/libretro_mapper.cpp  its keyMap, the keys the core hands to DOSBox: the keys of a
#                                 standard 101-key board (no Windows keys, and no media keys)
#   libretro.h (libretro-common)  the number each RETROK_ name has, which is what the core is told
#
# It writes ruby-dos-emulator/lib/ruby_dos_emulator/keyboard.rb (a name and a number for each key)
# and lib/vblank/ir/keyboard_keys.rb (the names alone, for a build that has no emulator), so the two
# cannot disagree. Run it again, by hand, when the core's commit moves:
#
#   ruby tools/make_dos_keys.rb dosbox-svn/libretro/libretro_mapper.cpp \
#        libretro-common/include/libretro.h
#
# A key is named key_ and its libretro name in lower case, except where a PC keycap says it another
# way (RENAMES): key_a, key_1, key_f5, key_enter, key_left_shift, key_kp_enter.

RENAMES = {
  "RETURN" => "enter", "LSHIFT" => "left_shift", "RSHIFT" => "right_shift", "LCTRL" => "left_ctrl",
  "RCTRL" => "right_ctrl", "LALT" => "left_alt", "RALT" => "right_alt", "CAPSLOCK" => "caps_lock",
  "SCROLLOCK" => "scroll_lock", "NUMLOCK" => "num_lock", "SYSREQ" => "print_screen",
  "PAGEUP" => "page_up", "PAGEDOWN" => "page_down", "LEFTBRACKET" => "left_bracket",
  "RIGHTBRACKET" => "right_bracket", "BACKQUOTE" => "backquote"
}.freeze

mapper, header = ARGV
abort "usage: make_dos_keys.rb libretro_mapper.cpp libretro.h" unless mapper && header

taken = File.read(mapper)[/keyMap\[\]\s*=\s*\{(.*?)\{\s*0\s*\}/m, 1].scan(/RETROK_(\w+)\s*,/).flatten
numbers = File.read(header).scan(/RETROK_(\w+)\s*=\s*(\d+)/).to_h { |name, number| [name, Integer(number)] }
abort "the mapper names no keys" if taken.empty?

keys = taken.map do |retro|
  number = numbers.fetch(retro) { abort "libretro.h has no RETROK_#{retro}" }
  name = RENAMES.fetch(retro) { retro.downcase.sub(/\Akp_?/, "kp_") }
  ["key_#{name}", number]
end.sort_by(&:last)
abort "two keys have one name" unless keys.map(&:first).uniq.size == keys.size
abort "two keys have one number" unless keys.map(&:last).uniq.size == keys.size

root = File.expand_path("..", __dir__)
note = "# Written by tools/make_dos_keys.rb from the DOS core's key map. Do not edit it."

File.binwrite(File.join(root, "ruby-dos-emulator/lib/ruby_dos_emulator/keyboard.rb"), <<~RUBY)
  # frozen_string_literal: true

  #{note}

  module RubyDOSEmulator
    # The 101 keys of a standard PC keyboard (the core has no Windows keys), by name, with the number
    # libretro gives each (RETROK_*), which is what the core is told (Core#press). Core::KEYS holds
    # these and the names a DOS game's pad uses.
    module Keyboard
      KEYS = {
  #{keys.map { |name, number| "      #{name}: #{number}," }.join("\n")}
      }.freeze
    end
  end
RUBY

File.binwrite(File.join(root, "lib/vblank/ir/keyboard_keys.rb"), <<~RUBY)
  # frozen_string_literal: true

  #{note}

  module VBlank
    module IR
      module Buttons
        # A PC keyboard's keys, one name for each: the same names in a test, a film and a tape.
        # The list is written from the DOS emulator's key table (RubyDOSEmulator::Keyboard::KEYS)
        # and is only a source of names here: a build holds them without the emulator.
        KEYBOARD_NAMES = %i[
  #{keys.map(&:first).each_slice(6).map { |row| "      #{row.join(' ')}" }.join("\n")}
        ].freeze
      end
    end
  end
RUBY
puts "#{keys.size} keys"
