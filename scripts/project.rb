require 'xcodeproj'
p = Xcodeproj::Project.new('EnglishLex.xcodeproj')
a = p.new_target(:application,'EnglishLex',:ios,'17.0')
u = p.new_target(:ui_test_bundle,'EnglishLexUITests',:ios,'17.0')
u.add_dependency(a)
signing=p.main_group.new_file('Signing.xcconfig')
a.build_configurations.each{|c| c.base_configuration_reference=signing}
[a,u].each do |t|
 t.build_configurations.each do |c|
  c.build_settings.merge!({'SWIFT_VERSION'=>'5.0','GENERATE_INFOPLIST_FILE'=>'YES','PRODUCT_BUNDLE_IDENTIFIER'=>"local.study.#{t.name}",'TARGETED_DEVICE_FAMILY'=>'1','IPHONEOS_DEPLOYMENT_TARGET'=>'17.0'})
  if t==a
   c.build_settings.merge!({'INFOPLIST_FILE'=>'ios/Info.plist','INFOPLIST_KEY_UILaunchScreen_Generation'=>'YES','INFOPLIST_KEY_UIApplicationSceneManifest_Generation'=>'YES'})
  else
   c.build_settings['TEST_TARGET_NAME']=a.name
  end
 end
 files=t==a ? Dir['{packages,ios/EnglishLex}/**/*.swift'] : Dir['ios/UITests/*.swift']
 t.add_file_references(files.map{|f|p.main_group.new_file(f)})
end
a.resources_build_phase.add_file_reference(p.main_group.new_file('fixtures/demo.zip'))
a.resources_build_phase.add_file_reference(p.main_group.new_file("fixtures/observations/sample-a.json"))
{'open-spaced-repetition/swift-fsrs'=>['FSRS','6.0.0'],'weichsel/ZIPFoundation'=>['ZIPFoundation','0.9.19']}.each do |repo,(name,v)|
 ref=p.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
 ref.relative_path=".build/checkouts/#{repo.split("/").last}"
 p.root_object.package_references << ref
 prod=p.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
 prod.product_name=name
 a.package_product_dependencies << prod
 b=p.new(Xcodeproj::Project::Object::PBXBuildFile)
 b.product_ref=prod
 a.frameworks_build_phase.files << b
end
p.save
s=Xcodeproj::XCScheme.new
s.add_build_target(a)
s.set_launch_target(a)
s.add_test_target(u)
s.save_as(p.path,'EnglishLex',true)
