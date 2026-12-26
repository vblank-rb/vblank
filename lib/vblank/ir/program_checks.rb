# frozen_string_literal: true

module VBlank
  module IR
    # What a build asks of a program before it makes anything from it, written once. Two kinds of
    # caller run these: VBlank.build, before it makes a cartridge, and a game's test players
    # (Testing::BuildChecks), before they play a test's program. When each wrote its own list, a
    # check one of them gained was missing from the other: a test played and passed a game the
    # build refuses, or failed far down a lowering where the build names the line.
    #
    # The order is the build's. First the tree is proved well-formed (Verifier). That checks the
    # library's own consistency, not the developer's game, so a malformed tree is a VBlank bug and
    # raises at once, before it can reach the guardrails and a backend and fail cryptically two
    # passes downstream. One mismatch is the author's: a number the game works out, handed to a
    # verb that takes only a written one. That one raises Guardrails::ValidationError naming the
    # verb and the line. Then the guardrails walk the tree and report what they find. Nothing is
    # fixed for the author.
    module ProgramChecks
      module_function

      # Raises on the first fault in +program+'s tree. A debug_halt build stops here, its tree cut
      # short on purpose (+cut_short+), and so does the interpreter's own run, which plays a game
      # whatever its console's build would say of it (Testing::BuildChecks).
      def refuse_malformed!(program, progress: Messages::Progress.silent, cut_short: false)
        progress.step("Checking program")
        Verifier.verify!(program)
        Verifier.refuse_unset_reads!(program) unless cut_short
        program
      end

      # The proof above, then the guardrails' Report of what +checks+ found in +program+.
      def findings_for!(program, checks: Guardrails.default_checks, progress: Messages::Progress.silent)
        refuse_malformed!(program, progress: progress)
        progress.step("Checking for mistakes")
        Guardrails::Validator.new(checks: checks, progress: progress).run(program, autofix: false)
      end

      # What a caller that builds a console's cartridge next is told before that build: the
      # guardrails' Report, and the checks left for after it.
      BeforeBuild = Data.define(:report, :waiting)

      # As #findings_for!, before a build of a console's cartridge. A check that needs what that
      # build makes of the game (one that answers #waits_for_build? yes) is left for after it, so
      # the game is not lowered twice to answer it. Where the other checks stop the build, no build
      # comes, and it runs now.
      def findings_before_build!(program, checks:, progress: Messages::Progress.silent)
        refuse_malformed!(program, progress: progress)
        waiting = checks.select { |check| check.respond_to?(:waits_for_build?) && check.waits_for_build?(program) }
        progress.step("Checking for mistakes")
        report = Guardrails::Validator.new(checks: checks - waiting, progress: progress).run(program, autofix: false)
        return BeforeBuild.new(report: report, waiting: waiting) if report.errors.empty?

        BeforeBuild.new(report: with_waiting_findings(report, waiting, program, at: report.findings.size), waiting: [])
      end

      # +report+ with what the checks of +waiting+ find in +program+, put in at the place +at+: after
      # what the checks before the build found, and before what the build added. What one of them
      # refuses is told by it alone: the build's own word of the same thing is dropped.
      def with_waiting_findings(report, waiting, program, at:)
        found = waiting.flat_map { |check| check.detect(program) }
        refused = found.select(&:error?).filter_map(&:subject)
        kept = report.findings.reject { |finding| refused.include?(finding.subject) }
        report.with(findings: kept.insert(at, *found))
      end
    end
  end
end
