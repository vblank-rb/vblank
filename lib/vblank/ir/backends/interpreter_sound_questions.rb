# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The sound program's own, which the checked runs set on and read from their interpreter:
      # what a run of a built game (CartridgeHeadlessRun, Computer::HeadlessRun) does not answer.
      # A build keeps no timeline of its blanks and wakes, and nothing tells it when to do a thing,
      # so each of these fails the test that asks it, saying where such a test goes.
      module InterpreterSoundQuestions
        # Each question by its method's name, with the words for what the test asks by it.
        QUESTIONS = {
          before_each_mix: "to watch each mix of sound as it is made",
          mix_lines_before_blank: "to move where the mix of sound is made",
          move_request_stamps: "to move the moments its sound requests are stamped at",
          move_sound_calls: "to move the moments its `now:` calls are made at",
          move_wakes: "to move the moments its sound timer wakes at",
          move_recording_calls: "to move the moments its recordings are played and stopped at",
          recording_calls_heard_at_wake: "for a recording to start at the wake that hears its call",
          start_recordings_late: "to start some of its recordings frames late",
          sound_timeline: "where each blank and sound wake of the game falls",
          sound_rounds: "which entries of the sound log a looped sound made coming round",
          sound_wake_moments: "for the moment of each sound wake",
          row_request_stamps: "for the moments its requests sent at a row are stamped at",
          heard_effects: "which sound effects each wake took in",
          effect_tick_wakes: "which wakes the effects' count came round on"
        }.freeze

        QUESTIONS.each do |name, words|
          question = "#{words} (`#{name}`)".dump
          class_eval("def #{name}(*, **, &) = raise(RunComparison::AsksTheInterpreter, #{question})",
                     __FILE__, __LINE__)
        end
      end
    end
  end
end
