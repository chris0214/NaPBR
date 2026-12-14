# Third-party notices

NaPBR's original contributions are available under the [MIT license](LICENSE.md).
The following materials retain their respective licenses.

## Material model

NaPBR follows the material layering model in the Academy Software Foundation's [OpenPBR Surface specification](https://academysoftwarefoundation.github.io/OpenPBR/). Blender's Principled BSDF served as a visual reference. The real-time shading pipeline, material inspector and migration tools were developed for Unity and VRChat.

## Rendering references and adaptations

NaPBR draws on Silent's [Filamented 1.4.0](https://github.com/s-ilent/Filamented/tree/c60c974eed103898d6a4e08cb97979cc1e59fbad) and [Google Filament](https://github.com/google/filament), Copyright (C) 2020 Google, Inc. Both projects use the [Apache License 2.0](LUTs/LICENSE-Zeltner-LTC.txt).

- **Glints.** NaPBR's [glint shader](Shaders/Library/BSDF/BSDF_Glint2025.hlsl) adapts Filamented's [glint implementation](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/SharedGlintyBRDF.hlsl) of the method by [Kemppinen et al.](https://doi.org/10.1145/3763282). NaPBR changes the UV footprint, sampling, normalization and layer weighting.
- **World lighting and mirrors.** Filamented informed NaPBR's lighting integration, Built-in forward passes and [rough mirror filtering](Shaders/Library/Lighting/Light_VRCMirror.hlsl). See Filamented's [mirror sampler and its source credit](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/FilamentLightMirror.cginc#L7).
- **Light probes.** NaPBR's [probe code](Shaders/Library/Lighting/Light_SH_ZH3.hlsl) uses [ZH3](https://research.activision.com/publications/2024/05/ZH3_QUADRATIC_ZONAL_HARMONICS) and retains a function for Geomerics' nonlinear reconstruction. [Filamented's probe implementation](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/SharedSHLib.hlsl#L33-L37) credits [pema99's Unity example](https://gist.github.com/pema99/f735ca33d1299abe0e143ee94fc61e73).

Unity built-in Standard Shader conventions and source portions, Copyright (c) 2016 Unity Technologies. The [MIT permission notice and disclaimer](LICENSE.md) apply to those portions with that copyright notice.

## LTC sheen data

Tizian Zeltner, Brent Burley and Matt Jen-Yuan Chiang, [Practical Multiple-Scattering Sheen Using Linearly Transformed Cosines](https://tizianzeltner.com/projects/Zeltner2022Practical/sheen.pdf), SIGGRAPH 2022.

The unmodified [source table](https://github.com/tizian/ltc-sheen/tree/92624114a8ffc433389256f79a10332e54ba17f6) is in the repository at `tools/ltc_table_sheen_volume.npy`. The generator checks its SHA-256, fills skipped matrices from the closest fitted knots, zeros their albedo and converts the table to the half-float RGBA texture `LUTs/LUT_NaOpenPBR_Fuzz_ZeltnerLTC.exr`. The source and derived table are distributed under [Apache License 2.0](LUTs/LICENSE-Zeltner-LTC.txt).

## Optional integrations

[Bakery](https://geom.io/bakery/wiki/index.php?title=Manual), REDSIM's [VRChat Light Volumes](https://github.com/REDSIM/VRCLightVolumes) and PiMaker's [LTCGI](https://github.com/PiMaker/ltcgi) are optional and installed separately. Their runtime packages, the Unity Editor, the VRChat SDK and the Bistro demonstration assets are not included in this distribution.
