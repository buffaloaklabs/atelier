# Third-party licenses

Drawing Room is licensed under the GNU Affero General Public License, version 3 (`LICENSE`). It builds on the packages below, each under its own license, every one compatible with the AGPL v3. Each license was checked against the package's own checkout at the version `Package.resolved` pins.

| Package | Version | Used by | License | License file |
|---|---|---|---|---|
| [swift-argument-parser](https://github.com/apple/swift-argument-parser) | 1.8.2 | `AtelierCLIKit`, the `atelier` command | Apache License 2.0 with the Swift project's Runtime Library Exception | `LICENSE.txt` |
| [ClaudeForFoundationModels](https://github.com/anthropics/ClaudeForFoundationModels) | 0.2.3 | `AtelierDevModels` | Apache License 2.0 | `LICENSE` |
| [Yams](https://github.com/jpsim/Yams) | 6.2.2 | `AtelierCore` (`Playbook/FrontMatter.swift`) | MIT License, copyright (c) 2016 JP Simard | `LICENSE` |
| [LibYAML](https://github.com/yaml/libyaml), vendored inside Yams as `CYaml` | as Yams vendors it | Yams | MIT License | Yams's `LICENSE` and README |
| [meshoptimizer](https://github.com/zeux/meshoptimizer), vendored as `Sources/CMeshOptimizer/` | pending: arrives with the `listing-importer` branch | pending | MIT License | pending: its license file goes beside the vendored source |

The Apache License 2.0 requires that a redistribution carry a copy of the license and any `NOTICE` file the package ships; neither swift-argument-parser nor ClaudeForFoundationModels ships a `NOTICE` file at these versions. The MIT License requires that its copyright and permission notice travel with the software.

Apple's system frameworks (Foundation, SwiftUI, AppKit, RealityKit, CoreGraphics, CoreText, ImageIO, SceneKit, USDKit, `SpatialPreview` and the rest) are part of the operating system and are not distributed with Drawing Room.
