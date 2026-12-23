# frozen_string_literal: true

require "test_helper"

# The words after ```ruby on a fence, which the docs site reads and a reader does not see:
# `picture=still|once|loop`, `frames=N`, `sound=...`, and `hold=right:20-45,left:70-110` for the
# buttons held while the picture is made. Frames count from 1 and both ends are held.
GuideMarker = Data.define(:presses, :problem) do
  self::Press = Data.define(:button, :frames)
  self::FRAMES_WHERE_NONE_IS_GIVEN = 120
  self::BUTTON_NAMES = Ractor.make_shareable((VBlank::IR::Buttons::NAMES + VBlank::IR::Buttons::OTHER_NAMES.keys).map(&:to_s))

  def self.parse(marker)
    settings = {}
    marker.split.each do |part|
      name, value = part.split("=", 2)
      return new(presses: [], problem: "#{part.inspect} is not a part of a fence") unless value && %w[picture frames sound hold].include?(name)

      settings[name] = value
    end
    problem = picture_problem(settings)
    return new(presses: [], problem: problem) if problem
    return new(presses: [], problem: nil) unless settings.key?("hold")

    parse_presses(settings["hold"], (settings["frames"] || self::FRAMES_WHERE_NONE_IS_GIVEN).to_i)
  end

  def self.picture_problem(settings)
    return "picture= is still, once or loop" if settings.key?("picture") && !%w[still once loop].include?(settings["picture"])
    return "frames= is a number" if settings.key?("frames") && !settings["frames"].match?(/\A\d+\z/)
    return unless settings.key?("hold")
    return "hold= goes only with a picture=" unless settings.key?("picture")

    "hold= does not go with sound=" if settings.key?("sound")
  end

  def self.parse_presses(text, frames)
    presses = text.split(",", -1).map do |press|
      found = press.match(/\A(\w+):(\d+)-(\d+)\z/)
      return new(presses: [], problem: "#{press.inspect} is not written as button:first-last") unless found

      button, first, last = found[1], found[2].to_i, found[3].to_i
      return new(presses: [], problem: "#{button} is not a button") unless self::BUTTON_NAMES.include?(button)
      return new(presses: [], problem: "#{press}: the frames are 1 to #{frames}, first to last") unless first >= 1 && first <= last && last <= frames

      self::Press.new(button.to_sym, first..last)
    end
    return new(presses: [], problem: "hold= is not written as button:first-last") if presses.empty?

    new(presses: presses, problem: nil)
  end
end
