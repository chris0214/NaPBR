# NaPBR

面向 **VRChat PC 世界**的写实材质着色器。
使用了 GPT6.3 Astra 协助进行开发/Debug

**1.0.0-beta.1** · Unity 2022.3 · Built-in Forward · Windows / Direct3D 11 · Shader Model 5.0 · Linear

[安装与使用](#安装与使用) · [技术来源与致谢](#技术来源与致谢) · [技术参考](#技术参考) · [开发与验证](tools/README.md) · [许可](#许可)

## 安装与使用

1. 确认工程使用 **Linear** 颜色空间。Gamma 工程会触发着色器编译错误。首次切换到 Linear 后若仍有旧错误，请重新导入 NaPBR 的 Shaders 目录。
2. 从仓库下载并解压源码，或克隆到 Unity 工程外。只需要 [`Packages/com.na.openpbr`](Packages/com.na.openpbr) 这个目录。
3. 在 Unity 的 **Window → Package Manager → + → Add package from disk** 中选择该目录下的 [`package.json`](Packages/com.na.openpbr/package.json)。也可以直接将整个 `com.na.openpbr` 目录放进工程的 `Packages`。两种方式任选其一。
4. 新建材质，选择 `Na-OpenPBR/OpenPBR`。在面板顶栏选一个预设，或从「表面」开始指定贴图。切换到「完整」可调整高级参数，搜索支持中、英、日文以及 `_SpecularRoughness` 这类属性名。

### 世界光照

基础包可独立使用，支持 Unity 光照贴图、光照探针、反射探针与 [Bakery](https://geom.io/bakery/wiki/index.php?title=Manual) 的 SH、RNM、MonoSH 等数据。可选的 [VRChat Light Volumes](https://github.com/REDSIM/VRCLightVolumes) 和 [LTCGI](https://github.com/PiMaker/ltcgi) 需在世界工程中另行安装和布置。

启用插件时请使用**可写的本地包或嵌入包**。编辑器会根据已安装的光照接口更新 `OpenPBR_ExternalPackages.hlsl`。只读 Git 包缓存无法自动更新这个文件。建议每个世界使用独立副本，避免不同工程的插件配置互相覆盖。可在「世界光照 → 场景引用」检查材质和控制器。

## 技术来源与致谢

NaPBR 依据 ASWF 的 [OpenPBR Surface 规范](https://academysoftwarefoundation.github.io/OpenPBR/) 设计材质分层，外观参考 Blender 的 Principled BSDF。我们为 Unity 和 VRChat 编写了实时着色管线、材质面板和迁移工具。

- **Shader 实现**　感谢 Silent 的 [Filamented 1.4.0](https://github.com/s-ilent/Filamented/tree/c60c974eed103898d6a4e08cb97979cc1e59fbad)。我们改写了它的[微闪光实现](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/SharedGlintyBRDF.hlsl)，参考了它的世界光照接入和[粗糙镜面采样](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/FilamentLightMirror.cginc#L7)。其他工程参考包括 [Google Filament](https://github.com/google/filament) 和 Unity 内置 Standard Shader。微闪光算法见 [Kemppinen 等人的论文](https://doi.org/10.1145/3763282)。
- **光照探针**　NaPBR 使用 [ZH3](https://research.activision.com/publications/2024/05/ZH3_QUADRATIC_ZONAL_HARMONICS) 重建探针光照，源码还保留了 Geomerics 的非线性重建函数。[Filamented 的探针模块](https://github.com/s-ilent/Filamented/blob/c60c974eed103898d6a4e08cb97979cc1e59fbad/Filamented/SharedSHLib.hlsl#L33-L37) 引用了 [pema99 的 Unity 示例](https://gist.github.com/pema99/f735ca33d1299abe0e143ee94fc61e73)。
- **绒毛数据**　Tizian Zeltner、Brent Burley 和 Matt Jen-Yuan Chiang 公开的 [LTC Sheen 拟合表](https://github.com/tizian/ltc-sheen/tree/92624114a8ffc433389256f79a10332e54ba17f6) 是包内绒毛查找贴图的源数据。NaPBR 的[生成工具](tools/generate_luts.py)补齐缺失采样并转换为 EXR。
- **可选光照支持**　感谢 [Bakery](https://geom.io/bakery/wiki/index.php?title=Manual)、[REDSIM 的 VRChat Light Volumes](https://github.com/REDSIM/VRCLightVolumes) 和 [PiMaker 的 LTCGI](https://github.com/PiMaker/ltcgi)。这些插件需另行安装。

包内的[第三方声明](Packages/com.na.openpbr/Third%20Party%20Notices.md)列出了相关许可，并附有微闪光、镜面和探针模块的源码链接。

## 技术参考

以下按实现模块列出模型来源、论文和工程参考。NaPBR 对离线模型做了实时化取舍，具体公式、采样方式和预积分精度以源码为准。

<details open>
<summary><strong>材质模型与光学</strong></summary>

| 对应实现 | 原始资料 |
| --- | --- |
| 材质参数与分层 | ASWF · [OpenPBR Surface 规范](https://academysoftwarefoundation.github.io/OpenPBR/) · [参考实现](https://github.com/AcademySoftwareFoundation/OpenPBR) |
| 粗糙漫反射 | Portsmouth、Kutz、Hill · [EON: A Practical Energy-Preserving Rough Diffuse BRDF](https://jcgt.org/published/0014/01/06/) · 2025 |
| GGX、遮蔽与可见法线采样 | Walter 等 · [Microfacet Models for Refraction through Rough Surfaces](https://www.graphics.cornell.edu/~bjw/microfacetbsdf.pdf) · 2007<br>Heitz · [Masking-Shadowing](https://jcgt.org/published/0003/02/03/) · 2014、[Sampling the GGX Distribution of Visible Normals](https://jcgt.org/published/0007/04/01/) · 2018 |
| 金属反射与预设 | Hoffman · [Fresnel Equations Considered Harmful](https://doi.org/10.2312/mam.20191305) · 2019<br>Johnson、Christy · [Optical Constants of the Noble Metals](https://doi.org/10.1103/PhysRevB.6.4370) · 1972 |
| 多次散射与环境光预积分 | Kulla、Conty · [Revisiting Physically Based Shading at Imageworks](https://blog.selfshadow.com/publications/s2017-shading-course/imageworks/s2017_pbs_imageworks_slides_v2.pdf) · 2017<br>Karis · [Real Shading in Unreal Engine 4](https://cdn2.unrealengine.com/Resources/files/2013SiggraphPresentationsNotes-26915738.pdf) · 2013<br>Fdez-Agüera · [Multiple-Scattering Microfacet Model for Real-Time IBL](https://jcgt.org/published/0008/01/03/) · 2019 |
| 绒毛 | Zeltner、Burley、Chiang · [Practical Multiple-Scattering Sheen Using Linearly Transformed Cosines](https://tizianzeltner.com/projects/Zeltner2022Practical/sheen.pdf) · 2022 · [拟合数据](https://github.com/tizian/ltc-sheen/tree/92624114a8ffc433389256f79a10332e54ba17f6) |
| 薄膜干涉 | Belcour、Barla · [A Practical Extension to Microfacet Theory for the Modeling of Varying Iridescence](https://belcour.github.io/blog/research/publication/2017/05/01/brdf-thin-film.html) · 2017 |
| 微闪光 | Kemppinen 等 · [Evaluating and Sampling Glinty NDFs in Constant Time](https://doi.org/10.1145/3763282) · 2025 |
| 次表面扩散 | Burley · [Extending the Disney BRDF to a BSDF with Integrated Subsurface Scattering](https://blog.selfshadow.com/publications/s2015-shading-course/burley/s2015_pbs_disney_bsdf_notes.pdf) · 2015 |

</details>

<details>
<summary><strong>光照、采样与工程实现</strong></summary>

| 对应实现 | 原始资料 |
| --- | --- |
| 几何高光抗锯齿 | Tokuyoshi、Kaplanyan · [Improved Geometric Specular Antialiasing](https://yusuketokuyoshi.com/papers/2019/ImprovedGeometricSpecularAA.pdf) · 2019 |
| 探针重建 | Roughton 等 · [ZH3: Quadratic Zonal Harmonics](https://research.activision.com/publications/2024/05/ZH3_QUADRATIC_ZONAL_HARMONICS) · 2024 |
| 环境遮蔽 | Jimenez 等 · [Practical Real-Time Strategies for Accurate Indirect Occlusion](https://research.activision.com/publications/archives/practical-real-time-strategies-for-accurate-indirect-occlusion) · 2016，采用其中的多次反弹近似<br>Lagarde、de Rousiers · [Moving Frostbite to PBR](https://blog.selfshadow.com/publications/s2014-shading-course/frostbite/s2014_pbs_frostbite_slides.pdf) · 2014 |
| 面光源 | Heitz 等 · [Real-Time Polygonal-Light Shading with Linearly Transformed Cosines](https://doi.org/10.1145/2897824.2925895) · 2016。面光积分由 LTCGI 提供 |
| 法线阴影与随机平铺 | Vorontsov · [Normal Mapping Shadows](https://enbdev.com/NormalMappingShadows.pdf) · [Procedural Stochastic Textures by Tiling and Blending](https://thomasdeliot.wixsite.com/blog/single-post/2018/10/08/procedural-stochastic-textures-by-tiling-and-blending-gpu-zen-2) |
| 实时材质与 Unity 适配 | [Google Filament](https://github.com/google/filament) · [Silent 的 Filamented](https://github.com/s-ilent/Filamented) · [Unity 本地包安装说明](https://docs.unity3d.com/2022.3/Documentation/Manual/upm-ui-local.html) |

</details>

## 许可

NaPBR 原创部分采用 [MIT](LICENSE)。绒毛拟合数据、派生查找表及相关第三方实现保留各自许可，详见[第三方声明](Packages/com.na.openpbr/Third%20Party%20Notices.md)。仓库不包含 VRChat SDK、光照插件或 Bistro 展示世界。
