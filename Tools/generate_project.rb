#!/usr/bin/env ruby
# Regenerates SonosWidget.xcodeproj from the folders on disk.
#
# The project file is checked in, so you only need this after adding or removing source
# files outside Xcode:
#
#   gem install xcodeproj
#   ruby Tools/generate_project.rb

require 'xcodeproj'

ROOT = File.expand_path('..', __dir__)
Dir.chdir(ROOT)

BUNDLE_ID = 'com.jonbobrow.SonosWidget'
# The Apple developer team both targets are signed with.
TEAM_ID = '63KWA2RPU8'
DEPLOYMENT_TARGET = '17.0'

project = Xcodeproj::Project.new('SonosWidget.xcodeproj')
project.root_object.attributes['LastUpgradeCheck'] = '1500'
project.root_object.attributes['BuildIndependentTargetsInParallel'] = '1'

app = project.new_target(:application, 'SonosWidget', :ios, DEPLOYMENT_TARGET, nil, :swift)
widget = project.new_target(:app_extension, 'SonosWidgetExtension', :ios, DEPLOYMENT_TARGET, nil, :swift)

# xcodeproj links Foundation through a path pinned to one SDK version. Swift links system
# frameworks automatically, so drop it and keep the project portable across Xcode versions.
[app, widget].each do |target|
  target.frameworks_build_phase.files.to_a.each do |build_file|
    ref = build_file.file_ref
    target.frameworks_build_phase.remove_build_file(build_file)
    ref.remove_from_project if ref && ref.referrers.all? { |r| r.is_a?(Xcodeproj::Project::Object::PBXGroup) }
  end
end

def swift_files(dir)
  Dir.glob(File.join(dir, '**', '*.swift')).sort
end

# Adds every Swift file under `dir` to a group and to each listed target.
def add_sources(project, group_name, dir, targets)
  group = project.main_group.new_group(group_name, dir)
  swift_files(dir).each do |path|
    relative = path.sub("#{dir}/", '')
    parent = group
    File.dirname(relative).split('/').reject { |part| part == '.' }.each do |part|
      parent = parent[part] || parent.new_group(part, part)
    end
    ref = parent.new_file(File.basename(path))
    targets.each { |target| target.add_file_references([ref]) }
  end
  group
end

# Shared: the SOAP core, intents and widget views, compiled into both targets.
add_sources(project, 'Shared', 'Shared', [app, widget])
app_group = add_sources(project, 'App', 'App', [app])
widget_group = add_sources(project, 'Widget', 'Widget', [widget])

assets = app_group.new_file('Assets.xcassets')
app.add_resources([assets])
app_group.new_file('Info.plist')
app_group.new_file('SonosWidget.entitlements')
widget_group.new_file('Info.plist')
widget_group.new_file('SonosWidgetExtension.entitlements')

# The app embeds the widget extension.
app.add_dependency(widget)
embed = app.new_copy_files_build_phase('Embed Foundation Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
embed_file = embed.add_file_reference(widget.product_reference)
embed_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

common = {
  'SWIFT_VERSION' => '5.0',
  'IPHONEOS_DEPLOYMENT_TARGET' => DEPLOYMENT_TARGET,
  'TARGETED_DEVICE_FAMILY' => '1',
  'MARKETING_VERSION' => '1.0',
  'CURRENT_PROJECT_VERSION' => '1',
  'CODE_SIGN_STYLE' => 'Automatic',
  'DEVELOPMENT_TEAM' => TEAM_ID,
  'GENERATE_INFOPLIST_FILE' => 'YES',
  'INFOPLIST_KEY_CFBundleDisplayName' => 'Sonos Widget',
  'SWIFT_EMIT_LOC_STRINGS' => 'YES',
  'ENABLE_USER_SCRIPT_SANDBOXING' => 'YES',
}

app.build_configurations.each do |config|
  config.build_settings.merge!(common)
  config.build_settings.merge!(
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'PRODUCT_BUNDLE_IDENTIFIER' => BUNDLE_ID,
    'INFOPLIST_FILE' => 'App/Info.plist',
    'CODE_SIGN_ENTITLEMENTS' => 'App/SonosWidget.entitlements',
    'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon',
    'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME' => 'AccentColor',
    'ENABLE_PREVIEWS' => 'YES',
    'INFOPLIST_KEY_UIApplicationSceneManifest_Generation' => 'YES',
    'INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents' => 'YES',
    'INFOPLIST_KEY_UILaunchScreen_Generation' => 'YES',
    'INFOPLIST_KEY_UISupportedInterfaceOrientations' => 'UIInterfaceOrientationPortrait',
    'INFOPLIST_KEY_LSApplicationCategoryType' => 'public.app-category.music',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks'],
  )
end

widget.build_configurations.each do |config|
  config.build_settings.merge!(common)
  config.build_settings.merge!(
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'PRODUCT_BUNDLE_IDENTIFIER' => "#{BUNDLE_ID}.Widget",
    'INFOPLIST_FILE' => 'Widget/Info.plist',
    'CODE_SIGN_ENTITLEMENTS' => 'Widget/SonosWidgetExtension.entitlements',
    'INFOPLIST_KEY_NSHumanReadableCopyright' => '',
    'SKIP_INSTALL' => 'YES',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks'],
  )
end

project.build_configurations.each do |config|
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = DEPLOYMENT_TARGET
  config.build_settings['SWIFT_VERSION'] = '5.0'
end

project.save

scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.set_launch_target(app)
scheme.save_as(project.path, 'SonosWidget', true)

puts "Wrote #{project.path}"
puts "  app sources:    #{app.source_build_phase.files.count}"
puts "  widget sources: #{widget.source_build_phase.files.count}"
