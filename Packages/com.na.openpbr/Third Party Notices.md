# Third-party notices

NaPBR's original contributions are available under the [MIT license](LICENSE.md).
The following materials retain their respective licenses.

## LTC sheen data

Tizian Zeltner, Brent Burley and Matt Jen-Yuan Chiang, [Practical Multiple-Scattering Sheen Using Linearly Transformed Cosines](https://tizianzeltner.com/projects/Zeltner2022Practical/sheen.pdf), SIGGRAPH 2022.

The unmodified [source table](https://github.com/tizian/ltc-sheen/tree/92624114a8ffc433389256f79a10332e54ba17f6) is in the repository at `tools/ltc_table_sheen_volume.npy`. The generator checks its SHA-256, fills skipped matrices from the closest fitted knots, zeros their albedo and converts the table to the half-float RGBA texture `LUTs/LUT_NaOpenPBR_Fuzz_ZeltnerLTC.exr`. The source and derived table are distributed under [Apache License 2.0](LUTs/LICENSE-Zeltner-LTC.txt).

## Rendering references and adaptations

- [Filamented](https://github.com/s-ilent/Filamented) by Silent, version 1.4.0, and [Filament](https://github.com/google/filament), Copyright (C) 2020 Google, Inc. [Apache License 2.0](LUTs/LICENSE-Zeltner-LTC.txt). NaPBR adapts the glint approach, light integration patterns and Built-in forward-pass conventions for its own BSDF, material inputs and shader variants. The glint implementation uses a revised UV footprint, normalization and layer weighting based on [Kemppinen et al.](https://doi.org/10.1145/3763282).
- Unity built-in shader conventions and source portions, Copyright (c) 2016 Unity Technologies. The [MIT permission notice and disclaimer](LICENSE.md) apply to those portions with that copyright notice.

## Optional integrations

Bakery, LTCGI and VRChat Light Volumes are separate products. Their runtime packages, the Unity Editor, the VRChat SDK and the Bistro demonstration assets are not included in this distribution.
