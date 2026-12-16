# frozen_string_literal: true

require "pathname"

module VBlank
  # The folder the library was loaded from, as Rails.root is an application's.
  ROOT = Ractor.make_shareable(Pathname.new(__dir__).parent.parent)

  def self.root = ROOT

  # The folder of the library's own Ruby files, with a slash at the end, for telling a path of VBlank's own from a game's.
  LIBRARY_FOLDER = "#{ROOT.join('lib')}/".freeze

  # The emulator gems that sit in this repository, whose Ruby runs where no game wrote it: a played
  # cartridge's finalizer asks its reader (`Probe#closed?`) between two lines of whatever Ruby is
  # running, a build included.
  EMULATOR_LIBRARIES = Ractor.make_shareable(Dir.glob("#{ROOT}/ruby-*-emulator/lib/"))
end
