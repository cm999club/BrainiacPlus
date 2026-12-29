import sys
path = sys.argv[1]
text = open(path).read()
assert text.count("    scheme: {}\n") == 1
text = text.replace("    scheme: {}\n", "    scheme:\n      testTargets: [BarUITests]\n")
text = text.rstrip("\n") + """
  BarUITests:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - path: ../../lab/ios
        includes: ["*.swift"]
    dependencies:
      - target: BrainiacPlus
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.cm999club.brainiacplus.uitests
        GENERATE_INFOPLIST_FILE: YES
        TARGETED_DEVICE_FAMILY: "1,2"
"""
open(path, "w").write(text)
