# frozen_string_literal: true

require "tmpdir"

module VBlank
  module IR
    module Backends
      module Computer
        # Runs a program a computer build made (a C program zig compiled, a script for node or for
        # Ruby), holds it to a time and a size, and reads how it ended. What it runs is the caller's
        # to say, so every build for a computer is held to the same things.
        module ProgramRun
          # What a run gave back: what the program printed and what it wrote to its error stream.
          Output = Data.define(:printed, :complaints)

          # The code a built program ends with when the game went wrong (rg_fault in the runtime,
          # RG_GAME_WENT_WRONG there): pushed onto a full list, played a recording nobody
          # declared. Any other way of stopping is the program's own failure.
          GAME_WENT_WRONG = 3

          # The most a program run by #run may print before the system stops it. What it
          # prints is kept in a file, and a game stuck in a loop that prints on every pass would
          # otherwise fill the disk for as long as it is given. A long run that prints every
          # frame's picture comes to a small part of this.
          MOST_PRINTED_BYTES = 2 * 1024 * 1024 * 1024

          # Whether the system holds a program to a file size itself, as it runs. Windows does
          # not, so there the files it prints into are looked at while it runs.
          SYSTEM_HOLDS_FILE_SIZE = Process.const_defined?(:RLIMIT_FSIZE)

          # How long between those looks.
          SECONDS_BETWEEN_SIZE_LOOKS = 0.05

          module_function

          # Runs the program +exe+ with +args+, feeding it +input+, and gives back what it
          # printed. One still running after +seconds+ is stopped and reported: a game that loops
          # without ever waiting for the screen never ends on its own, where the interpreter
          # stops it at its step budget.
          #
          # What it reads and prints are files, read back once it has ended, and not pipes read
          # while it runs. A pipe holds a little and then makes the program wait for its reader,
          # and a reader in Ruby takes its turn again for every piece, behind every other thread
          # that is busy, since Ruby runs one thread at a time. Beside a few busy threads a
          # program that ends in a second took minutes that way, and +seconds+ ran out on a
          # program that was only waiting to be read. Through files its run is its own.
          #
          # With +complaints+ true it gives back what it printed and what it wrote to its error
          # stream, as Output.
          def run(exe, args: [], input: "", env: {}, seconds: 60, complaints: false, most_printed_bytes: MOST_PRINTED_BYTES)
            Dir.mktmpdir("vblank-run") do |dir|
              fed, printed, complained = %w[fed printed complained].map { |name| File.join(dir, name) }
              File.binwrite(fed, input)
              limits = SYSTEM_HOLDS_FILE_SIZE ? { rlimit_fsize: most_printed_bytes } : {}
              pid = Process.spawn(env, exe, *args.map(&:to_s), in: fed, out: printed, err: complained, **limits)
              waiter = Process.detach(pid)
              begin
                finished = wait_for_exit(waiter, seconds, [printed, complained], most_printed_bytes)
              ensure
                # Stopped on every way out that leaves it running: out of time, too much printed,
                # or this thread interrupted while it waited. The folder it prints into goes when
                # this returns, and Windows removes no file a program still holds.
                if waiter.alive?
                  kill_if_running(pid)
                  waiter.join
                end
              end
              status = waiter.value
              refuse_too_much_printed!(exe, [printed, complained], most_printed_bytes)
              raise Error, "#{File.basename(exe)} was still running after #{seconds} seconds, and was stopped" unless finished

              refuse_unsuccessful_exit!(exe, status, File.read(complained))
              complaints ? Output.new(printed: File.read(printed), complaints: File.read(complained)) : File.read(printed)
            end
          end

          # Waits +seconds+ for the program +waiter+ watches, and gives nil where it still runs.
          # Where the system holds no file size, the wait also ends once +outputs+ pass +most+.
          def wait_for_exit(waiter, seconds, outputs, most)
            return waiter.join(seconds) if SYSTEM_HOLDS_FILE_SIZE

            stop_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
            until waiter.join(SECONDS_BETWEEN_SIZE_LOOKS)
              return nil if printed_past?(outputs, most) || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= stop_at
            end
            waiter
          end

          def printed_past?(outputs, most) = outputs.any? { |path| File.size(path) > most }

          # A program that printed more than +most+ bytes, where the system let it.
          def refuse_too_much_printed!(exe, outputs, most)
            return unless printed_past?(outputs, most)

            raise Error, "#{File.basename(exe)} printed more than #{most} bytes, and was stopped"
          end

          # Raises for a program that did not end well: IR::ProgramError, with the program's own
          # sentence, for a game that went wrong — the error the interpreter raises for the same
          # game — and Error for anything else, a crash or a check the compiler put in.
          def refuse_unsuccessful_exit!(exe, status, complaint)
            return if status.success?
            raise IR::ProgramError, complaint.strip if status.exitstatus == GAME_WENT_WRONG

            raise Error, "#{File.basename(exe)} stopped (#{status}):\n#{complaint}"
          end

          # Ends a program that may already have ended. Public for Native::FinalStateRun, which
          # starts its program itself.
          def kill_if_running(pid)
            Process.kill(:KILL, pid)
          rescue Errno::ESRCH
            nil
          end
        end
      end
    end
  end
end
