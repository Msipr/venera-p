import subprocess
import os
import sys
import httpx


def require_nonempty(path):
    if not os.path.isfile(path) or os.path.getsize(path) == 0:
        print(f"ERROR: expected non-empty file not found: {path}",
              file=sys.stderr)
        sys.exit(1)
    print(f"OK: {path} ({os.path.getsize(path)} bytes)")


file = open('pubspec.yaml', 'r')
content = file.read()
file.close()

subprocess.run(["flutter", "build", "windows", "--release"],
               shell=True, check=True)

require_nonempty("build/windows/x64/runner/Release/venera-p.exe")

if os.path.exists("build/app-windows.zip"):
    os.remove("build/app-windows.zip")

version = str.split(str.split(content, 'version: ')[1], '+')[0]

zip_path = f"build/windows/Venera-P-{version}-windows.zip"
subprocess.run(["tar", "-a", "-c", "-f", zip_path,
                "-C", "build/windows/x64/runner/Release", "*"],
               shell=True, check=True)
require_nonempty(zip_path)

issContent = ""
file = open('windows/build.iss', 'r')
issContent = file.read()
newContent = issContent
newContent = newContent.replace("{{version}}", version)
newContent = newContent.replace("{{root_path}}", os.getcwd())
file.close()

try:
    file = open('windows/build.iss', 'w')
    file.write(newContent)
    file.close()

    if not os.path.exists("windows/ChineseSimplified.isl"):
        # download ChineseSimplified.isl
        url = "https://cdn.jsdelivr.net/gh/kira-96/Inno-Setup-Chinese-Simplified-Translation@latest/ChineseSimplified.isl"
        response = httpx.get(url)
        response.raise_for_status()
        with open('windows/ChineseSimplified.isl', 'wb') as file:
            file.write(response.content)

    subprocess.run(["iscc", "windows/build.iss"], shell=True, check=True)
finally:
    with open('windows/build.iss', 'w') as file:
        file.write(issContent)

require_nonempty(
    f"build/windows/Venera-P-{version}-windows-installer.exe")
