# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      # The topics the docs group the errors page under, each with its heading. Their order
      # here is the order the docs show them.
      #
      # A check takes the topic of what the author was working on when they got it. A part
      # that is not made yet goes with its subject: a sound a build does not make yet is under
      # sound. To add a check, give it a `TOPIC`, one of these keys.
      TOPICS = Ractor.make_shareable({
        backgrounds: "Backgrounds and the screen",
        sprites: "Sprites and pictures",
        effects: "Fades, lights and effects",
        sound: "Music and sound",
        speed: "The game loop and speed",
        data: "Ruby and the game's data",
        console: "The console the game is built for",
      })
    end
  end
end
