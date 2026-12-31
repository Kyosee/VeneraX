# Verify that the standard and HarmonyOS dependency graphs only differ in
# explicitly reviewed packages whose constraints come from their SDKs.
require 'yaml'

standard = YAML.safe_load(File.read('pubspec.lock'))
ohos = YAML.safe_load(File.read('pubspec.ohos.lock'))
allowed = %w[intl matcher meta test_api vector_math].sort
abort 'SDK compatibility bounds disagree' unless standard.fetch('sdks') == ohos.fetch('sdks')
a = standard.fetch('packages')
b = ohos.fetch('packages')
abort 'SDK dependency graph package names disagree' unless a.keys.sort == b.keys.sort
changed = a.keys.select { |name| a.fetch(name) != b.fetch(name) }.sort
abort "Unreviewed SDK lock differences: #{(changed - allowed).join(', ')}" unless (changed - allowed).empty?
changed.each do |name|
  valid = [a.fetch(name), b.fetch(name)].all? do |pkg|
    pkg.fetch('source') == 'hosted' && pkg.fetch('description').fetch('url') == 'https://pub.dev' &&
      pkg.fetch('description').fetch('sha256').match?(/\A[0-9a-f]{64}\z/)
  end
  abort "Unexpected source change for #{name}" unless valid
  puts "#{name}: standard #{a.fetch(name).fetch('version')}; OHOS #{b.fetch(name).fetch('version')}"
end
puts "SDK lock graphs verified (#{a.size} packages, #{changed.size} reviewed differences)"
