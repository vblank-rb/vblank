# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # How dark a game's light can be, worked out before the game runs, for a build that
          # makes only a light that leaves full black outside it: every value its darkness can
          # have must darken all the way, or not at all.
          #
          # The darkness is a variable, which the game writes: the light's own, and the copies
          # an iris keeps to give it back. So the values are followed from every write of it,
          # through plain copies from one variable to another, down to written numbers. A
          # product of two such is followed too, which is how a scene switches a light off
          # (IR::LightScenes). Any other write makes the darkness one the build cannot tell.
          class LightDarkness
            # What is wrong with the light: the line to write a number at, and the darkness
            # that is part of the way, or nil where the build cannot tell it.
            Fault = Data.define(:line, :darkness)

            # A write the values cannot be followed through, at +line+.
            class Untold < StandardError
              attr_reader :line

              def initialize(line)
                super()
                @line = line
              end
            end

            # The most values a darkness is followed to, past which the build cannot tell.
            MOST_VALUES = 32

            # Variables a console writes with instructions no node declares.
            UNDECLARED = Ractor.make_shareable(IR::Clock::OFFSETS)

            def initialize(program, plan)
              @program = program
              @plan = plan
              @light = IR::LightScenes.light_of(program)
            end

            # What is wrong, or nil where every value is all the way dark or not dark at all.
            def fault
              found = values_of(@light.amount, @light.source)
              darkness, line = found.find { |value, _| partly_dark?(value) }
              darkness && Fault.new(line: line, darkness: darkness)
            rescue Untold => e
              Fault.new(line: e.line, darkness: nil)
            end

            private

            def partly_dark?(percent)
              FadeSteps.sixteenths(percent).between?(1, FadeSteps::DISPLAY - 1)
            end

            # Every value +node+ can come to, each with the line it was written at, +line+
            # where the write has none of its own.
            def values_of(node, line)
              known = @plan.folded(node)
              return { known => line } if known

              case node.kind
              when :var_ref then variable_values(node.name, line)
              when :binop then product_values(node, line)
              else raise Untold, line
              end
            end

            def product_values(node, line)
              raise Untold, line unless node.op == :*

              left = values_of(node.lhs, line)
              right = values_of(node.rhs, line)
              raise Untold, line if left.size * right.size > MOST_VALUES

              left.to_a.product(right.to_a).to_h do |(a, at), (b, other)|
                [IR::Int32.wrap(a * b), partly_dark?(a) ? at : other]
              end
            end

            # The values of the variable +name+: nought, which every variable starts at, and
            # what each write of it and of each variable copied into it gives.
            def variable_values(name, line)
              found = { 0 => line }
              waiting = [[name, line]]
              seen = Set[name]
              until waiting.empty?
                variable, from = waiting.pop
                writes_of(variable, from).each do |write|
                  at = line_to_name(variable, write, from)
                  source = copied_into(write)
                  if source
                    waiting << [source, at] if seen.add?(source)
                  else
                    found[written_number(write, at)] ||= at
                  end
                end
              end
              found
            end

            # The line a fault of +write+ is at. A write of the light's own numbers is where
            # the game wrote the darkness. A write of a variable of the game's is not: the line
            # to write a number at is the one that copies it, +from+.
            def line_to_name(variable, write, from)
              return from unless variable.start_with?("__")

              write.source || from
            end

            def writes_of(variable, line)
              writes = writers[variable]
              raise Untold, line if writes.nil? || UNDECLARED.include?(variable)

              writes
            end

            # The variable +write+ copies, or nil where it is not a plain copy.
            def copied_into(write)
              case write.kind
              when :copy then write.src
              when :set then write.value.name if write.value.kind == :var_ref
              end
            end

            # The number +write+ writes, where it is a written one.
            def written_number(write, line)
              number = @plan.folded(write.value) if write.kind == :set
              number or raise Untold, line
            end

            # Each variable's writes, in the order of the program.
            def writers
              @writers ||= @program.walk.each_with_object({}) do |node, found|
                written = node.own_variables_written
                next if written.equal?(IR::ANY) # raw instructions, which DOS has none of

                written.each { |variable| (found[variable] ||= []) << node }
              end
            end
          end
        end
      end
    end
  end
end
