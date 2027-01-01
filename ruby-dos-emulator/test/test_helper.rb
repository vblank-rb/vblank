# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "ruby_dos_emulator"

# The drives the tests make are kept in a folder of their own, shared by the processes of a run and removed by
# the one that made it, never in the user's cache (see test_cache_location.rb).
unless ENV.key?(RubyDOSEmulator::DriveCache::DIRECTORY_SETTING)
  ENV[RubyDOSEmulator::DriveCache::DIRECTORY_SETTING] = Dir.mktmpdir("ruby-dos-emulator-test-cache")
  tests_cache_made_by = Process.pid
  at_exit do
    FileUtils.rm_rf(ENV.fetch(RubyDOSEmulator::DriveCache::DIRECTORY_SETTING)) if Process.pid == tests_cache_made_by
  end
end

# A .COM program made by hand, for a test that needs the machine to run something: the bytes are
# machine code as Intel's manual encodes it, and DOS loads a .COM at offset 100h of a segment of its own.
module HandMadeProgram
  module_function

  # Sets mode 13h (AX = 0013h, INT 10h), points ES at A000h and fills 32000 words with +colour+ twice
  # over (REP STOSW), so every one of the 64000 pixels is +colour+, then loops forever.
  def fill_screen(colour)
    [0xB8, 0x13, 0x00, 0xCD, 0x10, # MOV AX,13h ; INT 10h
     0xB8, 0x00, 0xA0, 0x8E, 0xC0, # MOV AX,A000h ; MOV ES,AX
     0x31, 0xFF, # XOR DI,DI
     0xB9, 0x00, 0x7D, # MOV CX,32000
     0xB8, colour, colour, # MOV AX,colour*257
     0xF3, 0xAB, # REP STOSW
     0xEB, 0xFE].pack("C*") # JMP $
  end

  # Copies what port 60h (the keyboard's) says into the byte at 0000:0600h, again and again.
  def copy_keyboard_port
    [0x31, 0xC0, 0x8E, 0xD8, # XOR AX,AX ; MOV DS,AX
     0xE4, 0x60, # IN AL,60h
     0xA2, 0x00, 0x06, # MOV [0600h],AL
     0xEB, 0xF9].pack("C*") # JMP back to the IN
  end

  # Writes +value+ to the AdLib's register +register+ (the address to port 388h, the data to 389h), then loops forever.
  def write_adlib_register(register, value)
    [0xBA, 0x88, 0x03, # MOV DX,388h
     0xB0, register, 0xEE, # MOV AL,register ; OUT DX,AL
     0x42, 0xB0, value, 0xEE, # INC DX ; MOV AL,value ; OUT DX,AL
     0xEB, 0xFE].pack("C*") # JMP $
  end

  # Makes OUT.BIN (AH = 3Ch, INT 21h) and never closes it, then loops forever.
  def make_a_file_and_keep_it_open
    [0xB4, 0x3C, # MOV AH,3Ch
     0x31, 0xC9, # XOR CX,CX
     0xBA, 0x0B, 0x01, # MOV DX,010Bh, where the name is
     0xCD, 0x21, # INT 21h
     0xEB, 0xFE].pack("C*") + "OUT.BIN\0" # JMP $
  end

  # Writes 100 of its own bytes over OUT.BIN (AH = 3Ch, which empties a file that is there, and 40h)
  # and never closes it, then loops forever.
  def rewrite_a_file_and_keep_it_open
    [0xB4, 0x3C, # MOV AH,3Ch
     0x31, 0xC9, # XOR CX,CX
     0xBA, 0x17, 0x01, # MOV DX,0117h, where the name is
     0xCD, 0x21, # INT 21h
     0x89, 0xC3, # MOV BX,AX
     0xB4, 0x40, # MOV AH,40h
     0xB9, 0x64, 0x00, # MOV CX,100
     0xBA, 0x00, 0x01, # MOV DX,0100h
     0xCD, 0x21, # INT 21h
     0xEB, 0xFE].pack("C*") + "OUT.BIN\0" # JMP $
  end

  # Opens the expanded memory driver's device, EMMXXXX0 (AH = 3Dh, INT 21h), and never closes it.
  # When the open worked it puts a 1 in the byte at 0000:0600h. Then it loops forever.
  def open_the_ems_device
    [0xB8, 0x00, 0x3D, # MOV AX,3D00h
     0xBA, 0x15, 0x01, # MOV DX,0115h, where the name is
     0xCD, 0x21, # INT 21h
     0x72, 0x09, # JC to the loop when the open failed
     0x31, 0xC0, 0x8E, 0xD8, # XOR AX,AX ; MOV DS,AX
     0xC6, 0x06, 0x00, 0x06, 0x01, # MOV BYTE [0600h],1
     0xEB, 0xFE].pack("C*") + "EMMXXXX0\0" # JMP $
  end

  # The program written into a folder of its own as TEST.COM; the path is handed to the block.
  def written(program)
    Dir.mktmpdir("hand-made") do |dir|
      path = File.join(dir, "TEST.COM")
      File.binwrite(path, program)
      yield path
    end
  end
end
