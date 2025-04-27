# frozen_string_literal: true

require_relative '../lib/mongory'
require 'benchmark'

puts "1 == 1"
result = Benchmark.measure do
  1_000_000.times do
    1 == 1
    123 == 123
    123456789012345678 == 123456789012345678
    10**100 == 10**100
    1.1 == 1.1
  end
end
puts result

puts "Mongory.eq_ruby(1, 1) from Ruby"
result = Benchmark.measure do
  1_000_000.times do
      Mongory.eq_ruby(1, 1)
      Mongory.eq_ruby(123, 123)
      Mongory.eq_ruby(123456789012345678, 123456789012345678)
      Mongory.eq_ruby(10**100, 10**100)
      Mongory.eq_ruby(1.1, 1.1)
  end
end
puts result

puts "Mongory.eq(1, 1) from C"
result = Benchmark.measure do
  1_000_000.times do
    Mongory.eq(1, 1)
    Mongory.eq(123, 123)
    Mongory.eq(123456789012345678, 123456789012345678)
    Mongory.eq(10**100, 10**100)
    Mongory.eq(1.1, 1.1)
  end
end

puts result

puts "Mongory.eq(1, 1) from C method to_proc"
eq_proc = Mongory.method(:eq).to_proc
result = Benchmark.measure do
  1_000_000.times do
    eq_proc.call(1, 1)
    eq_proc.call(123, 123)
    eq_proc.call(123456789012345678, 123456789012345678)
    eq_proc.call(10**100, 10**100)
    eq_proc.call(1.1, 1.1)
  end
end

puts result
