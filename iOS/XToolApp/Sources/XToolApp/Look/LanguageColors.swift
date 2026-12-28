// Made by Scripts/github-look.py from GitHub's Linguist (https://github.com/github-linguist/linguist).
// MIT License, Copyright (c) GitHub, Inc.
// swiftlint:disable type_body_length

enum LanguageColors {
    /// The color GitHub shows a language in, as hex
    static let all: [String: String] = Dictionary(
        list.split(separator: "\n").map { (String($0.dropFirst(7)), String($0.prefix(6))) },
        uniquingKeysWith: { first, _ in first }
    )

    private static let list = """
    814CCC 1C Enterprise
    38761D 2-Dimensional Array
    004289 4D
    E8274B ABAP
    555e25 ABAP CDS
    B9D9FF AGS Script
    34EB6B AIDL
    3AA2B5 AL
    D1E0DB ALGOL
    E6EFBB AMPL
    9DC3FF ANTLR
    2ACCA8 API Blueprint
    5A8164 APL
    eeeebb ARM Assembly
    9400ff ASP.NET
    1ac620 ATS
    882B0F ActionScript
    02f88c Ada
    800000 Adblock Filter List
    fa0f00 Adobe Font Metrics
    315665 Agda
    640ff8 Aiken
    154BF9 Aleo
    64C800 Alloy
    0D597F Alpine Abuild
    A89663 Altium Designer
    C7D7DC AngelScript
    A9CC29 Answer Set Programming
    A9157E Ant Build System
    ff269e Antlers
    d12127 ApacheConf
    1797c0 Apex
    0B3D91 Apollo Guidance Computer
    101F1F AppleScript
    aa2afe Arc
    0080ff ArkTS
    8ea8ff Artistic Style Configuration
    73a0c5 AsciiDoc
    a957b0 AspectJ
    6E4C13 Assembly
    ff5a03 Astro
    ff0000 Asymptote
    9CC134 Augeas
    6594b9 AutoHotkey
    1C3552 AutoIt
    6C5D95 AviSynth
    0040FF Avro IDL
    c30e9b Awk
    da7666 B
    8aa8c5 B (Formal Method)
    00e4ff B4X
    a855f7 BAML
    ff0000 BASIC
    004499 BBC BASIC
    CAFF42 BBCode
    b6d7e4 BIRD2
    2b7067 BQN
    FF5000 Ballerina
    C1F12E Batchfile
    a52f4e Beef
    8b83b5 Bend
    15A13C Berry
    778899 BibTeX
    519aba Bicep
    5562ac Bikeshed
    6A463F Bison
    00bce4 BitBake
    f7523f Blade
    00FFAE BlitzBasic
    cd6400 BlitzMax
    3584E4 Blueprint
    12223c Bluespec
    12223c Bluespec BH
    d4bec1 Boo
    c80fa0 Boogie
    2F2530 Brainfuck
    66AABB BrighterScript
    662D91 Brightscript
    ffd539 Browserslist
    F4AA41 Bru
    006bff BuildStream
    555555 C
    7355dd C#
    f34b7d C++
    2563eb C3
    0092d1 CAP CDS
    00A300 CLIPS
    00C0C0 CLLE
    DA3434 CMake
    F1A42B COLLADA
    006091 CQL
    244776 CSON
    663399 CSS
    237346 CSV
    5886E1 CUE
    00007a CWeb
    483465 Cabal Config
    22b638 Caddyfile
    00ef8b Cadence
    ff4a48 Cairo
    ff4a48 Cairo Zero
    3be133 CameLIGO
    00868B Cangjie
    c42727 Cap'n Proto
    222222 Carbon
    51732F Cedar
    dfa535 Ceylon
    8dc63f Chapel
    3f8000 ChucK
    707575 Circom
    ccccff Cirru
    db901e Clarion
    5546ff Clarity
    6a40fd Classic ASP
    3F85AF Clean
    E4E6F3 Click
    db5855 Clojure
    0d948f Closure Templates
    FFA000 Cloud Firestore Security Rules
    0009b5 Clue
    140f46 CodeQL
    244776 CoffeeScript
    ed2cd6 ColdFusion
    ed2cd6 ColdFusion CFC
    3fb68b Common Lisp
    B5314C Common Workflow Language
    3d6bfc Compact
    B0CE4E Component Pascal
    E15A29 Cooklang
    000100 Crystal
    1a1a1a Csound
    1a1a1a Csound Document
    1a1a1a Csound Score
    3A4E3A Cuda
    531242 Curry
    00b3fd Cylc
    34c0eb Cypher
    fedf5b Cython
    ba595e D
    526ee8 D2
    F7E17C DAX
    447265 DM
    FFEC25 Dafny
    8eff23 Darcs Patch
    00B4AB Dart
    d3d3d3 Daslang
    ff5f1f DataFlex
    003a52 DataWeave
    D70751 Debian Package Control File
    FBEE96 DenizenScript
    0068B5 Device Modeling Language
    dfafff Dhall
    aace60 DirectX 3D File
    384d54 Dockerfile
    cca760 Dogescript
    e5d559 Dotenv
    89421e Dune
    6c616e Dylan
    ccce35 E
    8a1267 ECL
    001d9d ECLiPSe
    a91e50 EJS
    a78649 EQ
    2af0ff Earthly
    2a5db0 EasyCrypt
    069406 Easybuild
    913960 Ecere Projects
    eb8131 Ecmarkup
    0dffe0 Edge
    31A7FF EdgeQL
    fff1f2 EditorConfig
    4d6977 Eiffel
    8847B9 Elixir
    60B5CC Elm
    55BB55 Elvish
    55BB55 Elvish Transcript
    c065db Emacs Lisp
    FFF4F3 EmberScript
    B83998 Erlang
    FF790B Euphoria
    b845fc F#
    572e30 F*
    FFDDBB FIGlet Font
    2f632f FIRRTL
    88ccff FLUX
    d37327 FPP
    636746 Factor
    7b9db4 Fancy
    14253c Fantom
    c37240 Faust
    fff3d7 Fennel
    F6B900 Filebench WML
    ed284a FlatBuffers
    d44a45 Flix
    ffcc33 Fluent
    341708 Forth
    4d41b1 Fortran
    4d41b1 Fortran Free Form
    141AC9 FreeBASIC
    0050b2 FreeMarker
    00cafe Frege
    5f021f Futhark
    D08CF2 G-code
    FFC766 GAML
    f49a22 GAMS
    0000cc GAP
    FFCFAB GCC Machine Description
    355570 GDScript
    478CBF GDShader
    003058 GEDCOM
    5686a5 GLSL
    FF6800 GSC
    71b417 Game Maker Language
    701516 Gemfile.lock
    ff6900 Gemini
    63408e Genero 4gl
    d8df39 Genero per
    fb855d Genie
    951531 Genshi
    9400ff Gentoo Ebuild
    9400ff Gentoo Eclass
    d20b00 Gerber Image
    5B2063 Gherkin
    F44D27 Git Attributes
    F44D27 Git Commit
    F44D27 Git Config
    F44D27 Git Revision List
    ffaff3 Gleam
    F5835F Glimmer JS
    3178c6 Glimmer TS
    c1ac7f Glyph
    226c57 Gno
    f0a9f0 Gnuplot
    00ADD8 Go
    00ADD8 Go Checksums
    00ADD8 Go Module
    00ADD8 Go Template
    00ADD8 Go Workspace
    355570 Godot Resource
    88562A Golo
    40E0D0 Goose
    82937f Gosu
    615f8b Grace
    02303a Gradle
    02303a Gradle Kotlin DSL
    ff0000 Grammatical Framework
    e10098 GraphQL
    2596be Graphviz (DOT)
    4298b8 Groovy
    4298b8 Groovy Server Pages
    7fe719 GtkRC
    106da9 HAProxy
    844FBA HCL
    4F3A4F HIP
    2ba84a HLASM
    aace60 HLSL
    9ff8ee HOCON
    e34c26 HTML
    2e1052 HTML+ECR
    6e4a7e HTML+EEX
    701516 HTML+ERB
    4f5d95 HTML+PHP
    512be4 HTML+Razor
    005C9C HTTP
    f68712 HXML
    878787 Hack
    ece2a9 Haml
    f7931e Handlebars
    0e60e3 Harbour
    9d7424 Hare
    5e5086 Haskell
    df7900 Haxe
    dce200 HiveQL
    ffefaf HolyC
    308888 Hosts File
    FF0288 Hurl
    7790B2 Hy
    a3522f IDL
    0000cc IGOR Pro
    512BD4 IL Assembly
    d1dbe0 INI
    2D68B1 ISPC
    b30000 Idris
    000000 Ignore List
    3a6be0 ImHex Pattern Language
    99AAFF ImageJ Macro
    16cec6 Imba
    54463a Indent Profile
    264b99 Inno Setup
    a9188d Io
    078193 Ioke
    FEFE00 Isabelle
    FEFE00 Isabelle ROOT
    9EEDFF J
    b07219 JAR Manifest
    FF0303 JASS
    d90e09 JCL
    DBCA00 JFlex
    292929 JSON
    292929 JSON with Comments
    267CB9 JSON5
    0c479c JSONLD
    40d47e JSONiq
    FC792D Jac
    ab8b4b Jai
    0886a5 Janet
    d03600 Jasmin
    b07219 Java
    2A6277 Java Properties
    2A6277 Java Server Pages
    2A6277 Java Template Engine
    f1e05a JavaScript
    f1e05a JavaScript+ERB
    15c213 Jest Snapshot
    21D789 JetBrains MPS
    a52a22 Jinja
    56b3cb Jison
    56b3cb Jison Lex
    843179 Jolie
    0064bd Jsonnet
    a270ba Julia
    a270ba Julia REPL
    DA5B0B Jupyter Notebook
    384d54 Just
    7ABABF KCL
    ffb3b3 KDL
    4195c5 KFramework
    28430A KRL
    773b37 Kaitai Struct
    6f8042 KakouneScript
    5C6BC0 KerML
    41adf0 KerboScript
    2f4aab KiCad Layout
    2f4aab KiCad Legacy Layout
    2f4aab KiCad Schematic
    B9D9B9 KoLmafia ASH
    215166 Koka
    A97BFF Kotlin
    4C3023 LFE
    185619 LLVM
    6E8B3D LLVM TableGen
    cc9900 LOLCODE
    3d9970 LSL
    fede06 LabVIEW
    8027a3 Lambdapi
    2c8c87 Langium
    2980B9 Lark
    999999 Lasso
    f2a542 Latte
    3d6ac9 Lean
    C4FFC2 Leo
    1d365d Less
    DBCA00 Lex
    0e74ff LigoLANG
    9ccc7c LilyPond
    67b8de Liquid
    990066 Liquidsoap
    315665 Literate Agda
    244776 Literate CoffeeScript
    5e5086 Literate Haskell
    0c5ba5 LiveCode Script
    499886 LiveScript
    f95428 Lobster
    295b9a Logtalk
    652B81 LookML
    000080 Lua
    00A2FF Luau
    179C7D M3U
    e16737 MATLAB
    00a6a6 MAXScript
    fcb32c MDX
    8a4a2b METAFONT
    5EC8DB MLIR
    62A8D6 MQL4
    4A76B8 MQL5
    b7e1f4 MTML
    d8ffff Macaulay2
    427819 Makefile
    7e858d Mako
    00476d Maple
    083fa1 Markdown
    42bff2 Marko
    f97732 Mask
    0530ad Mathematical Programming System
    c4a79c Max
    6a5acd MeTTa
    ff2b2b Mercury
    ff3670 Mermaid
    007800 Meson
    2b6cb0 MetaPost
    8f14e9 Metal
    4B4A56 MiniScript
    ff1111 MiniYAML
    06a9e6 MiniZinc
    02b046 Mint
    c7a938 Mirah
    de1d31 Modelica
    10253f Modula-2
    223388 Modula-3
    ff4c1f Mojo
    8D6747 Monkey C
    b92381 MoonBit
    ff4585 MoonScript
    fbb03b Motoko
    005daa Motorola 68K Assembly
    4a137a Move
    724b3b Mustache
    28431f NCL
    00356B NMODL
    cb3837 NPM Config
    111522 NWScript
    1d2c4e Nasal
    990000 Nearley
    3d3c6e Nemerle
    0aa0ff NetLinx
    747faa NetLinx+ERB
    ff6375 NetLogo
    87AED7 NewLisp
    0DC09D Nextflow
    009639 Nginx
    E0C3FC Nickel
    ffc200 Nim
    009917 Nit
    7e7eff Nix
    2f1f49 Noir
    c9df40 Nu
    9C8AF9 NumPy
    3d8137 Nunjucks
    4E9906 Nushell
    85ea2d OASv2-json
    85ea2d OASv2-yaml
    85ea2d OASv3-json
    85ea2d OASv3-yaml
    ef7a08 OCaml
    a0e0a0 OMNeT++ MSG
    08607c OMNeT++ NED
    424893 ObjectScript
    438eff Objective-C
    6866fb Objective-C++
    ff0c5a Objective-J
    60AFFE Odin
    cabbff Omgrofl
    f7ede0 Opal
    7d9199 Open Policy Agent
    85ea2d OpenAPI Specification v2
    85ea2d OpenAPI Specification v3
    ed2e2d OpenCL
    5ce600 OpenEdge ABL
    AA70FF OpenQASM
    e5cd45 OpenSCAD
    476732 Option List
    77aa99 Org
    78b355 OverPy
    cce2aa OverpassQL
    cdd0e3 Oxygene
    fab738 Oz
    7055b5 P4
    0d00ff PDDL
    234d6b PEG.js
    4F5D95 PHP
    0f62fe PL/I
    dad8d8 PLSQL
    336790 PLpgSQL
    6bac65 POV-Ray SDL
    F7A8B8 Pact
    cc0000 Pan
    6600cc Papyrus
    f3ca0a Parrot
    E3F171 Pascal
    dbb284 Pawn
    C76F5B Pep8
    0298c3 Perl
    6067af PicoLisp
    fcd7de PigLatin
    005390 Pike
    FFD343 Pip Requirements
    6b9543 Pkl
    fbbd16 PlantUML
    d80074 PogoScript
    ae81ff Polar
    f8bd00 Portugol
    dc3a0c PostCSS
    da291c PostScript
    d38e0d Power Query
    8f0f8d PowerBuilder
    012456 PowerShell
    c8506d Praat
    0c344b Prisma
    bb8368 Pro*C
    0096D8 Processing
    3B2F63 Procfile
    74283c Prolog
    de0000 Promela
    7fa2a7 Propeller Spin
    a86454 Pug
    302B6D Puppet
    5a6986 PureBasic
    1D222D PureScript
    ee1e10 Pyret
    3572A5 Python
    3572A5 Python console
    3572A5 Python traceback
    fed659 Q#
    44a51c QML
    00b841 Qt Script
    882233 Quake
    975777 QuakeC
    58C42E Quartus Simulation IP
    008080 QuickBASIC
    9d6ce5 Quint
    198CE7 R
    77d9fb RAML
    2C97FA RAScript
    701516 RBS
    701516 RDoc
    d90e09 REXX
    198ce7 RMarkdown
    a62c00 RON
    22314e ROS Interface
    2BDE21 RPGLE
    665a4e RUNOFF
    3c5caa Racket
    9d5200 Ragel
    0000fb Raku
    fffaa0 Rascal
    ed5051 ReScript
    ff5847 Reason
    ff5847 ReasonLIGO
    358a5b Rebol
    0673ba Record Jar
    f50000 Red
    f44336 Redscript
    009a00 Regular Expression
    ff7f7f Ren'Py
    FFDAB3 Rez
    FBA63B Rhai
    2D54CB Ring
    A71E49 Riot
    00c0b5 RobotFramework
    7c38f5 Roc
    d0b68c Rocq Prover
    ecdebe Roff
    ecdebe Roff Manpage
    cc0088 Rouge
    DE3941 RouterOS Script
    701516 Ruby
    dea584 Rust
    B34936 SAS
    c6538c SCSS
    4E8D83 SIP
    0C4597 SPARQL
    3F3F3F SQF
    e38c00 SQL
    e38c00 SQLPL
    348a34 SRecode Template
    373b5e STL
    ff9900 SVG
    259dd5 Sail
    57bcad Salt
    a53b70 Sass
    c22d40 Scala
    bd181a Scaml
    fdc700 Scenic
    1e4aec Scheme
    ca0f21 Scilab
    0579aa Self
    222c37 ShaderLab
    89e051 Shell
    cecfcb ShellCheck Config
    120F14 Shen
    005AE1 Silverstripe Templates
    C9BFED Simple File Verification
    64E6AD Singularity
    dea584 Skip
    FF9800 Skript
    1fbec9 Slang
    007eff Slash
    003fa2 Slice
    2b2b2b Slim
    2379F4 Slint
    c94949 SmPL
    596706 Smalltalk
    f0c040 Smarty
    c44536 Smithy
    419179 Snakemake
    AA6746 Solidity
    f69e1d SourcePawn
    a5318a SpiceDB Schema
    800000 Squirrel
    b2011d Stan
    dc566d Standard ML
    76d275 Starlark
    1a5f91 Stata
    3fb34f StringTemplate
    ff6347 Stylus
    9e0101 SubRip Text
    2fcc9f SugarSS
    46390b SuperCollider
    ff00a0 SurrealQL
    ffcc99 Survex data
    ff3e00 Svelte
    00F58C Sway
    198ce7 Sweave
    F05138 Swift
    3F51B5 SysML
    DAE1C2 SystemVerilog
    A0AA87 TI Program
    C40023 TL-Verilog
    4b0079 TLA
    f0c913 TMDL
    9c4221 TOML
    e38c00 TSQL
    6f00ff TSRX
    237346 TSV
    3178c6 TSX
    0178b8 TXL
    48b5ff Tact
    333333 Talon
    e4cc98 Tcl
    3D6117 TeX
    00B1BC Teal
    00004c Terra
    7b42bb Terraform Template
    c8506d TextGrid
    df66e4 TextMate Properties
    ffe7ac Textile
    D12127 Thrift
    c2c9fb Toit
    30A1F5 Tolk
    59316b Tor Config
    8ea64c Tree-sitter Query
    cf142b Turing
    c1d026 Twig
    3178c6 TypeScript
    4A3665 TypeSpec
    239dad Typst
    c87dff Uiua
    4e3617 Unified Parallel C
    222c37 Unity3D Asset
    9933cc Uno
    a54c4d UnrealScript
    36adbd Untyped Plutus Core
    ccccee UrWeb
    4f87c4 V
    867db1 VBA
    15dcdc VBScript
    148AA8 VCL
    adb2cb VHDL
    a56de2 Vala
    f26025 Valve Data Format
    507cff Velocity Template Language
    ff0080 Vento
    b2b7f8 Verilog
    518ef8 Verse
    27a357 Veryl
    61D790 Vespa Schema Definition
    199f4b Vim Help File
    199f4b Vim Snippet
    199f4b Vim script
    007030 Vim9 Script
    945db7 Visual Basic .NET
    2c6353 Visual Basic 6.0
    1F1F1F Volt
    41b883 Vue
    9F4CF2 Vyper
    42f1f4 WDL
    0391e3 WESL
    1a5e9a WGSL
    5b70bd Web Ontology Language
    04133b WebAssembly
    6250e7 WebAssembly Interface Type
    d5c397 Whiley
    fc5757 Wikitext
    52d5ff Windows Registry Entries
    ff0000 Witcher Script
    dd1100 Wolfram Language
    a23738 Wollok
    f7e43f World of Warcraft Addon Data
    383838 Wren
    4B6BEF X10
    99DA07 XC
    0060ac XML
    0060ac XML Property List
    5232e7 XQuery
    EB8CEB XSLT
    22a079 Xmake
    81bd41 Xojo
    285EEF Xonsh
    24255d Xtend
    cb171e YAML
    220000 YARA
    32AB90 YASnippet
    4B6C4B Yacc
    794932 Yul
    0d665e ZAP
    dc75e5 ZIL
    00BCD1 ZenScript
    118f9e Zephir
    ec915c Zig
    d67711 Zimpl
    ff7100 Zmodel
    ead7ac crontab
    913960 eC
    f59956 env-spec
    4aae47 fish
    00b171 hoon
    ec564c iCalendar
    c7254e jq
    1da6e0 kvlang
    2DC1F7 lsFusion
    3d57c3 mIRC Script
    E22837 mcfunction
    5f9ea0 mdsvex
    244963 mupad
    2d004d nanorc
    94B0C7 nesC
    b0b77e ooc
    2b5e82 pkg-config
    0040cd q
    141414 reStructuredText
    64b970 sed
    66D0DD templ
    00b8d4 ucode
    ee2647 vCard
    7582D1 wisp
    403a40 xBase
    """
}
