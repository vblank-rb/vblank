# frozen_string_literal: true

require "pathname"

module VBlank
  # The folder the library was loaded from, as Rails.root is an application's.
  ROOT = Ractor.make_shareable(Pathname.new(__dir__).parent.parent)

  def self.root = ROOT

  # The folder of the library's own Ruby files, with a slash at the end, for telling a path of VBlank's own from a game's.
  LIBRARY_FOLDER = "#{ROOT.join('lib')}/".freeze
end
