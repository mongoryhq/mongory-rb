# frozen_string_literal: true

require 'coverage'

# Prints per-file and total Ruby line/branch coverage using stdlib Coverage (zero gem deps).
module MongoryCoverageReporter
  ROW_FORMAT = "%<label>-42s Line: %<lp>5.1f%% (%<hit_l>3d/%<tot_l>3d)  Branch: %<bp>5.1f%% (%<hit_b>3d/%<tot_b>3d)\n"

  def self.summarize(result, lib_root)
    totals = { hit_l: 0, tot_l: 0, hit_b: 0, tot_b: 0 }
    result.select { |path, _| path.start_with?(lib_root) }.sort.each do |file, data|
      print_file_row(file.sub("#{lib_root}/", ''), data, totals)
    end
    print_row('TOTAL', totals)
    totals
  end

  def self.print_file_row(rel, data, totals)
    row = count_hits(data)
    row.each { |k, v| totals[k] += v }
    print_row(rel, row)
  end

  def self.count_hits(data)
    lines = data[:lines].compact
    branches = data[:branches].values.flat_map(&:values)
    { hit_l: lines.count(&:positive?), tot_l: lines.size, hit_b: branches.count(&:positive?), tot_b: branches.size }
  end

  def self.pct(hit, total)
    total.positive? ? (hit * 100.0 / total) : 100.0
  end

  def self.print_row(label, counts)
    printf(ROW_FORMAT, counts.merge(label: label,
                                    lp: pct(counts[:hit_l], counts[:tot_l]),
                                    bp: pct(counts[:hit_b], counts[:tot_b])))
  end

  def self.write_lcov(result, lib_root, out_path)
    return if out_path.nil? || out_path.empty?

    repo_root = File.expand_path('..', lib_root)
    File.open(out_path, 'w') do |io|
      result.select { |path, _| path.start_with?(lib_root) }.sort.each do |file, data|
        write_lcov_record(io, file.sub("#{repo_root}/", ''), data[:lines])
      end
    end
  end

  def self.write_lcov_record(io, rel_path, lines)
    io.puts("SF:#{rel_path}")
    lines.each_with_index { |hits, idx| io.puts("DA:#{idx + 1},#{hits}") unless hits.nil? }
    io.puts('end_of_record')
  end

  def self.enforce_threshold!(totals)
    min_line = Float(ENV.fetch('MIN_LINE_COVERAGE', '0'))
    return if min_line <= 0 || totals[:tot_l].zero?

    actual = totals[:hit_l] * 100.0 / totals[:tot_l]
    return if actual >= min_line

    warn format('ERROR: Ruby line coverage %<actual>.1f%% is below threshold %<min>.1f%%',
                actual: actual, min: min_line)
    exit(1)
  end
end

Coverage.start(lines: true, branches: true)

at_exit do
  status = $ERROR_INFO
  next if status.is_a?(SystemExit) && !status.success?

  result = Coverage.result
  lib_root = File.expand_path('../lib', __dir__)
  totals = MongoryCoverageReporter.summarize(result, lib_root)
  MongoryCoverageReporter.write_lcov(result, lib_root, ENV.fetch('LCOV_OUT', nil))
  MongoryCoverageReporter.enforce_threshold!(totals)
end

ARGV.replace(%w(spec --format progress)) if ARGV.empty?
load Gem.bin_path('rspec-core', 'rspec')
