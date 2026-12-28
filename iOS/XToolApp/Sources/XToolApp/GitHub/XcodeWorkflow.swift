import Foundation

/// The GitHub Actions workflow that builds an app with real Xcode, for Parity.
///
/// xtool adds it to the repo it runs in. Everything about the app comes from the inputs, so one repo can
/// build any number of apps.
enum XcodeWorkflow {
    static let file = "xtool-xcode-build.yml"
    static let path = ".github/workflows/\(file)"
    /// The secret with read access to the code of private apps, if they're in another repo
    static let secret = "REFERENCE_REPO_TOKEN"

    /// Whether a file on GitHub is this workflow. Its page may have changed the end of what was pasted.
    static func isCurrent(_ other: String?) -> Bool {
        other?.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let text = #"""
    name: Xcode build for xtool

    # Added by xtool. Builds an app with real Xcode and keeps it as a release, so that xtool can compare
    # its own build of the same commit with it. Only runs when it's started from xtool or by hand.
    # Macs are free in public repos. In private ones their minutes cost about ten times a Linux minute.
    #
    # An app whose code is in another private repo needs the secret REFERENCE_REPO_TOKEN: a fine-grained
    # token that can read that repo's contents.

    on:
      workflow_dispatch:
        inputs:
          repository:
            description: The app's repo (owner/name)
            required: true
          commit:
            description: Commit to build
            required: true
          project:
            description: Path of the .xcodeproj, .xcworkspace or XcodeGen project.yml (empty to look for it)
            default: ""
          scheme:
            description: Scheme to build (empty for the one named like the project, or else the first one)
            default: ""
          configuration:
            description: Build configuration
            default: Debug
          xcode:
            description: Xcode version, such as 26.3
            required: true
          tag:
            description: Tag of the release
            required: true
          title:
            description: Title of the release
            required: true

    run-name: ${{ inputs.title }}

    permissions:
      contents: write

    concurrency:
      group: ${{ inputs.tag }}

    jobs:
      build:
        runs-on: ${{ startsWith(inputs.xcode, '27') && 'xcode-27' || 'macos-26' }}
        timeout-minutes: 45
        env:
          REPOSITORY: ${{ inputs.repository }}
          COMMIT: ${{ inputs.commit }}
          PROJECT: ${{ inputs.project }}
          SCHEME: ${{ inputs.scheme }}
          CONFIGURATION: ${{ inputs.configuration }}
          XCODE: ${{ inputs.xcode }}
          TAG: ${{ inputs.tag }}
          TITLE: ${{ inputs.title }}
        steps:
          - name: Select Xcode
            run: |
              app="/Applications/Xcode_$XCODE.app"
              if [ ! -d "$app" ]; then app=$(ls -d "/Applications/Xcode_$XCODE".*app 2>/dev/null | head -1); fi
              if [ -z "$app" ]; then
                echo "::error::GitHub's Mac doesn't have Xcode $XCODE, only: $(ls /Applications | grep '^Xcode_' | tr '\n' ' ')"
                exit 1
              fi
              sudo xcode-select -s "$app"
              xcodebuild -version

          - name: Get the code
            uses: actions/checkout@v4
            with:
              repository: ${{ inputs.repository }}
              ref: ${{ inputs.commit }}
              token: ${{ inputs.repository != github.repository && secrets.REFERENCE_REPO_TOKEN || github.token }}
              persist-credentials: false
              path: app

          - name: Prepare the project
            working-directory: app
            run: |
              if [ -z "$PROJECT" ]; then
                PROJECT=$(find . -maxdepth 3 -name project.yml -not -path '*/Pods/*' | head -1)
              fi
              if [ -z "$PROJECT" ]; then
                PROJECT=$(find . -maxdepth 3 \( -name '*.xcworkspace' -o -name '*.xcodeproj' \) \
                  -not -path '*.xcodeproj/*' -not -path '*/Pods/*' | sort -r | head -1)
              fi
              if [ -z "$PROJECT" ] || [ ! -e "$PROJECT" ]; then
                echo "::error::There's no Xcode project to build."
                exit 1
              fi
              folder=$(dirname "$PROJECT")
              case "$PROJECT" in
                *.yml|*.yaml)
                  curl -fsSL -o "$RUNNER_TEMP/xcodegen.zip" \
                    https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
                  echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $RUNNER_TEMP/xcodegen.zip" \
                    | shasum -a 256 -c
                  unzip -q "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
                  (cd "$folder" && "$RUNNER_TEMP/xcodegen/bin/xcodegen" generate --spec "$(basename "$PROJECT")")
                  PROJECT=$(ls -td "$folder"/*.xcodeproj | head -1) ;;
              esac
              if [ -f "$folder/Podfile" ]; then
                if [ ! -d "$folder/Pods" ]; then (cd "$folder" && pod install); fi
                workspace=$(ls -d "$folder"/*.xcworkspace 2>/dev/null | head -1)
                PROJECT=${workspace:-$PROJECT}
              fi
              echo "PROJECT=$PROJECT" >> "$GITHUB_ENV"

          - name: Build with Xcode
            working-directory: app
            run: |
              set -o pipefail
              flag=-project
              case "$PROJECT" in *.xcworkspace) flag=-workspace ;; esac
              if [ -z "$SCHEME" ]; then
                schemes=$(xcodebuild -list -json "$flag" "$PROJECT" | jq -r '(.workspace // .project).schemes[]')
                name=$(basename "$PROJECT" | sed 's/\.[^.]*$//')
                if grep -qxF "$name" <<< "$schemes"; then SCHEME=$name
                else SCHEME=$(grep -Ev -- '-Package$|Tests$|^Pods' <<< "$schemes" | head -1); fi
              fi
              echo "Building $SCHEME ($CONFIGURATION) from $PROJECT"
              xcodebuild build "$flag" "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIGURATION" \
                -destination 'generic/platform=iOS' -derivedDataPath "$GITHUB_WORKSPACE/DerivedData" \
                -skipMacroValidation -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO \
                | tee "$GITHUB_WORKSPACE/xcodebuild.log" | xcbeautify --renderer github-actions
              echo "SCHEME=$SCHEME" >> "$GITHUB_ENV"

          - name: Keep the app as a release
            env:
              GH_TOKEN: ${{ github.token }}
            run: |
              products="DerivedData/Build/Products/$CONFIGURATION-iphoneos"
              app="$products/$SCHEME.app"
              if [ ! -d "$app" ]; then app=$(find "$products" -maxdepth 1 -name '*.app' | sort | head -1); fi
              if [ -z "$app" ]; then echo "::error::Xcode didn't make an app."; exit 1; fi
              mkdir out
              (cd "$(dirname "$app")" && zip -qry "$GITHUB_WORKSPACE/out/reference-app.zip" "$(basename "$app")")
              gzip -c xcodebuild.log > out/xcodebuild.log.gz
              {
                echo "Built with real Xcode for xtool's Parity page. Not signed."
                echo
                echo "| | |"
                echo "| --- | --- |"
                echo "| App | $(basename "$app") |"
                echo "| Repo | $REPOSITORY |"
                echo "| Commit | $COMMIT |"
                echo "| Configuration | $CONFIGURATION |"
                echo "| Xcode | $(xcodebuild -version | tr '\n' ' ') |"
              } > notes.md
              if gh release view "$TAG" --repo "$GITHUB_REPOSITORY" > /dev/null 2>&1; then
                gh release delete "$TAG" --repo "$GITHUB_REPOSITORY" --yes --cleanup-tag
              fi
              gh release create "$TAG" out/* --repo "$GITHUB_REPOSITORY" --prerelease --title "$TITLE" --notes-file notes.md

    """#
}
