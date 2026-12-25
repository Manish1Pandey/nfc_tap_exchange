#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint tap_exchange.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'tap_exchange'
  s.version          = '0.2.0'
  s.summary          = 'Touch two phones together to swap app data.'
  s.description      = <<-DESC
Swap contacts, links, files or app data between two phones by touch or code,
over an encrypted Bluetooth link.
                       DESC
  s.homepage         = 'https://flutterdev.in'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'Manish Kumar Panday'
  s.source           = { :path => '.' }
  s.source_files = 'tap_exchange/Sources/tap_exchange/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'tap_exchange_privacy' => ['tap_exchange/Sources/tap_exchange/PrivacyInfo.xcprivacy']}
end
