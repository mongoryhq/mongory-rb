# frozen_string_literal: true

# rubocop:disable Style/GlobalVars

require 'mkmf'
require 'rbconfig'

# Set the path to mongory-core
core_dir = File.expand_path('mongory-core', __dir__)
core_src_dir = File.join(core_dir, 'src')
core_include_dir = File.join(core_dir, 'include')

# Check if mongory-core submodule exists
unless Dir.exist?(core_dir)
  puts "Error: mongory-core submodule not found at #{core_dir}"
  puts 'Please run: git submodule update --init --recursive'
  exit 1
end

# mongory-core itself has zero third-party C library dependencies; extconf.rb compiles it directly

# Normalize compiler flags across GCC/Clang on CI (Ruby 2.6 on Ubuntu may inject clang-only warn flags)
def scrub_flags_from_config!(keys, patterns)
  [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].uniq.each do |cfg|
    keys.each do |k|
      next unless cfg[k]

      patterns.each do |pat|
        cfg[k] = cfg[k].gsub(/\b#{Regexp.escape(pat)}\b/, '')
      end
      cfg[k] = cfg[k].squeeze(' ').strip
    end
  end
end

gcc_like = RbConfig::CONFIG['GCC'] == 'yes' || RbConfig::CONFIG['CC'].to_s =~ /(gcc|cc)/
if gcc_like
  scrub_flags_from_config!(%w(warnflags cflags optflags debugflags), [
    '-Wno-self-assign',
    '-Wno-parentheses-equality',
    '-Wno-constant-logical-operand'
  ])
end

# Add include paths
$INCFLAGS << " -I#{core_include_dir}"

# Collect source files to compile directly into the extension
foundations_src = Dir.glob(File.join(core_src_dir, 'foundations', '*.c'))
matchers_src = Dir.glob(File.join(core_src_dir, 'matchers', '*.c'))

$CFLAGS << ' -std=c99 -Wall -Wextra -Wno-incompatible-pointer-types -Wno-int-conversion'
# Silence C90-style warnings on older GCC when standard flags are not fully applied by toolchains
$CFLAGS << ' -Wno-declaration-after-statement -Wno-discarded-qualifiers'
$CFLAGS << ' -O2' unless ENV['DEBUG']
$CFLAGS << ' -g -O0 -DDEBUG' if ENV['DEBUG']

# --- macOS (darwin) linking: avoid hard-linking libruby, let symbols resolve at load time
if RbConfig::CONFIG['host_os'] =~ /darwin/
  # Use dynamic_lookup so Ruby symbols (rb_*) are resolved by the host interpreter at dlopen time
  $LDFLAGS  << ' -Wl,-undefined,dynamic_lookup'
  $DLDFLAGS << ' -Wl,-undefined,dynamic_lookup'
elsif RbConfig::CONFIG['host_os'] !~ /mswin|mingw|android|haiku/
  # Avoid mkmf link probes (`have_library` -> `have_devel?` executable link test) which can fail
  # on prebuilt toolcache Rubies; pass -lpthread directly where POSIX pthreads may be separate.
  $LOCAL_LIBS << ' -lpthread' unless $LIBS.include?('-lpthread') || $LOCAL_LIBS.include?('-lpthread')
end

portable_linux_link = ENV['MONGORY_PORTABLE_LINK'] == '1' && RbConfig::CONFIG['host_os'] =~ /linux/
if portable_linux_link
  # Precompiled Linux binaries resolve Ruby C-API symbols against whichever interpreter dlopens them,
  # supporting both `--enable-shared` and `--disable-shared` host Rubies without `DT_NEEDED: libruby.so`.
  scrub_flags_from_config!(%w(DLDFLAGS LDFLAGS LIBS), %w(-Wl,--no-undefined --no-undefined -Wl,-z,defs))
end

# Let mkmf generate rules by listing all sources and corresponding objects
$INCFLAGS << ' -I.'
$INCFLAGS << " -I#{File.join(core_src_dir, 'foundations')}"
$INCFLAGS << " -I#{File.join(core_src_dir, 'matchers')}"
ext_src = Dir.glob(File.join(__dir__, '*.c')).map { |src| File.basename(src) }.sort
all_sources = ext_src + foundations_src + matchers_src
$srcs = all_sources
$objs = all_sources.map { |src| "#{File.basename(src, '.c')}.o" }

# Generate Makefile
create_makefile('mongory_ext')

puts 'extconf.rb completed successfully'
puts "Found #{foundations_src.length} foundation sources"
puts "Found #{matchers_src.length} matcher sources"
puts "Use 'make' to build the extension"

# Append Makefile rules: explicit compilation rules for submodule sources to avoid copying/linking files
mk = File.read('Makefile')

if RbConfig::CONFIG['host_os'] =~ /darwin/
  # --- sanitize Makefile to ensure no hard link against Ruby framework/libruby ---
  mk << <<~'MAKE'
  # --- darwin: force unlink from libruby (final override) ---
  LIBRUBYARG =
  LIBRUBYARG_SHARED =
  LIBRUBYARG_STATIC =
  LIBRUBY =
  LIBS =
  MAKE
elsif portable_linux_link
  mk << <<~'MAKE'
  # --- portable linux: resolve Ruby symbols from the host process at dlopen time ---
  LIBRUBYARG =
  LIBRUBYARG_SHARED =
  LIBRUBYARG_STATIC =
  LIBRUBY =
  MAKE
end

# rubocop:disable Layout/HeredocIndentation
rules = +"\n# --- custom rules for mongory-core submodule sources ---\n"
(foundations_src + matchers_src).each do |src|
  obj = "#{File.basename(src, '.c')}.o"
  rules << <<~MAKE
  #{obj}: #{src}
	$(ECHO) compiling $<
	$(Q) $(CC) $(INCFLAGS) $(CPPFLAGS) $(CFLAGS) $(COUTFLAG)$@ -c $(CSRCFLAG)$<

  MAKE
end

File.write('Makefile', mk + rules)
# rubocop:enable Layout/HeredocIndentation
# rubocop:enable Style/GlobalVars
