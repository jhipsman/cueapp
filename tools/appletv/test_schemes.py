"""A fresh Xcode checkout must launch the app even if it selects the UI test scheme."""
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

PROJECT = Path(__file__).resolve().parents[2] / "appletv/CueTV.xcodeproj"
SCHEMES = PROJECT / "xcshareddata/xcschemes"


class SchemeTests(unittest.TestCase):
    def test_run_builds_and_launches_only_cue(self):
        project = (PROJECT / "project.pbxproj").read_text()
        target = re.search(r"([A-F0-9]{24}) /\* CueTV \*/ = \{\s*isa = PBXNativeTarget;", project)
        self.assertIsNotNone(target)
        for name in ("CueTV", "CueRemoteTests"):
            with self.subTest(scheme=name):
                scheme = ET.parse(SCHEMES / (name + ".xcscheme"))
                builds = scheme.findall(".//BuildActionEntry[@buildForRunning='YES']/BuildableReference")
                self.assertEqual(len(builds), 1)
                launch = scheme.find("LaunchAction[@buildConfiguration='Debug']/BuildableProductRunnable/BuildableReference")
                self.assertIsNotNone(launch)
                self.assertEqual(launch.attrib, builds[0].attrib)
                self.assertEqual(launch.get("BlueprintIdentifier"), target.group(1))
                self.assertEqual(launch.get("BuildableName"), "Cue.app")
                self.assertEqual(launch.get("ReferencedContainer"), "container:CueTV.xcodeproj")

    def test_remote_tests_still_build_for_testing(self):
        scheme = ET.parse(SCHEMES / "CueRemoteTests.xcscheme")
        builds = scheme.findall(".//BuildActionEntry[@buildForTesting='YES']/BuildableReference")
        test = scheme.find("TestAction/Testables/TestableReference[@skipped='NO']/BuildableReference")
        self.assertIsNotNone(test)
        self.assertEqual(test.get("BuildableName"), "CueRemoteTests.xctest")
        self.assertIn(test.attrib, [ref.attrib for ref in builds])
