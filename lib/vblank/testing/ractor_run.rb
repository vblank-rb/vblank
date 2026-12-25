# frozen_string_literal: true

module VBlank
  module Testing
    # Whether this process plays its tests in Ractors: --ractor among the test options, or
    # MT_RACTOR set as minitest-ractor reads it, and no --no-ractor. Read as the process loads,
    # since methods are made as the test files load and minitest-ractor reads its flag only once
    # the run starts.
    RACTOR_RUN = (ARGV.include?("--ractor") || !["", "0", "false", "no"].include?(ENV.fetch("MT_RACTOR", "").strip.downcase)) &&
                 !ARGV.include?("--no-ractor")
  end
end
