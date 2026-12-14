# NaPBR

面向 **VRChat PC 世界**的写实材质着色器。NaPBR 采用 OpenPBR 的材质分层思路，让木器清漆、拉丝金属、织物和有色玻璃共用一套材质面板。针对 Unity 前向渲染，部分散射、折射和间接光使用实时近似。

**1.0.0-beta.1** · Unity 2022.3 · Built-in Forward · Windows / Direct3D 11 · Shader Model 5.0 · Linear

[安装与使用](#安装与使用) · [贴图约定](#贴图约定) · [渲染原理](#渲染原理) · [技术参考](#技术参考) · [开发与验证](tools/README.md)

## 安装与使用

1. 确认工程使用 **Linear** 颜色空间。Gamma 工程会触发着色器编译错误。首次切换到 Linear 后若仍有旧错误，请重新导入 NaPBR 的 Shaders 目录。
2. 从仓库下载并解压源码，或克隆到 Unity 工程外。只需要 [`Packages/com.na.openpbr`](Packages/com.na.openpbr) 这个目录。
3. 在 Unity 的 **Window → Package Manager → + → Add package from disk** 中选择该目录下的 [`package.json`](Packages/com.na.openpbr/package.json)。也可以直接将整个 `com.na.openpbr` 目录放进工程的 `Packages`。两种方式任选其一。
4. 新建材质，选择下表中的 Shader。在面板顶栏选一个预设，或从「表面」开始指定贴图。切换到「完整」可调整高级参数，搜索支持中、英、日文以及 `_SpecularRoughness` 这类属性名。

| Shader 菜单路径 | 用途 | 使用要点 |
| --- | --- | --- |
| `Na-OpenPBR/OpenPBR` | 建筑、道具、木材、金属、织物 | 从这里开始，按需开启材质层 |
| `Na-OpenPBR/Refraction` | 玻璃、酒液、薄片 | 从玻璃预设起步，调整厚度、透射色和吸收深度 |
| `Na-OpenPBR/Mirror` | VRChat 镜面 | 依赖 `VRC_MirrorReflection` 提供双眼纹理 |
| `Na-OpenPBR/Terrain Blend` | 四层地表网格 | 用权重图、顶点色或高度与坡度混合，支持世界空间投影 |

保留原有 Shader 路径和包标识，方便已有材质继续引用。迁移 Unity Standard 或支持的 Filamented 材质时，在 **Tools → NaPBR → Migrate Selected Materials** 中先选 **Preview**，检查报告后再迁移。建议保留默认的材质备份。

### 世界光照

基础包可独立使用，支持 Unity 光照贴图、光照探针、反射探针与 [Bakery](https://geom.io/bakery/wiki/index.php?title=Manual) 的 SH、RNM、MonoSH 等数据。可选的 [VRChat Light Volumes](https://github.com/REDSIM/VRCLightVolumes) 和 [LTCGI](https://github.com/PiMaker/ltcgi) 需在世界工程中另行安装和布置。

启用插件时请使用**可写的本地包或嵌入包**。编辑器会根据已安装的光照接口更新 `OpenPBR_ExternalPackages.hlsl`。只读 Git 包缓存无法自动更新这个文件。建议每个世界使用独立副本，避免不同工程的插件配置互相覆盖。可在「世界光照 → 场景引用」检查材质和控制器。

## 贴图约定

颜色贴图使用 sRGB，法线贴图按 Normal map 导入。通道贴图、厚度图和权重图关闭 sRGB。

| 通道布局 | R | G | B | A |
| --- | --- | --- | --- | --- |
| ORM | 环境遮蔽 | 粗糙度 | 金属度 | — |
| MOES | 金属度 | 环境遮蔽 | 自发光遮罩 | 光滑度 |
| Mask Map | 金属度 | 环境遮蔽 | 细节遮罩 | 光滑度 |
| 地形 ORMH | 环境遮蔽 | 粗糙度 | 金属度 | 混合高度 |

粗糙度和金属度滑块会乘以贴图值。要完整保留贴图变化，先把两者设为 **1**。自定义布局支持重新指定通道和反转粗糙度。厚度图的 R 控制厚度，G 控制次表面散射的曲率遮罩。

## 渲染原理

| 模块 | 实现 |
| --- | --- |
| [基础反射](Packages/com.na.openpbr/Shaders/Library/BSDF/BSDF_Microfacet.hlsl) | EON 描述粗糙漫反射。镜面使用 GGX 分布和高度相关的 Smith 遮蔽项，按几何法线在像素内的变化抑制高光闪烁。 |
| [金属与能量补偿](Packages/com.na.openpbr/Shaders/Library/BSDF/BSDF_Fresnel.hlsl) | F82 着色控制金属接近掠射角时的反射颜色。预积分 GGX 查找表提供方向反照率，用于补偿微表面间的多次反射，减轻粗糙金属过暗。 |
| [分层材质](Packages/com.na.openpbr/Shaders/Library/BSDF/OpenPBR_Evaluate.hlsl) | 清漆根据光线进入和离开涂层的透射率衰减底层。织物绒毛使用 LTC 查表，薄膜按光程差估算干涉色，微闪光根据像素在 UV 中覆盖的面积调整采样。 |
| [次表面散射](Packages/com.na.openpbr/Shaders/Library/BSDF/BSDF_Subsurface.hlsl) | 离线积分 Burley 扩散剖面。运行时结合表面曲率、RGB 散射半径与厚度近似局部散射和背光。 |
| [透射](Packages/com.na.openpbr/Shaders/Library/BSDF/BSDF_Transmission.hlsl) | 根据折射率与厚度估算屏幕偏移。透射色指定参考深度处剩余的光量，光程翻倍时各通道透射率变为原值的平方。色散使用 Cauchy 近似和阿贝数计算不同波长的折射率。 |
| [世界光照](Packages/com.na.openpbr/Shaders/Library/Lighting) | 将烘焙光照、探针与可选光源接入同一套材质求值。用 ZH3 重建低阶环境光的方向性，分别处理漫反射和镜面遮蔽。 |

### 使用边界

- 目标是 PC 内置前向管线。当前不提供 Quest / Android、URP 或 HDRP 版本。
- 折射依赖屏幕抓取，无法还原屏幕外的信息。多层透明物体仍受绘制顺序影响，建议将相互遮挡的酒液拆为独立渲染器。清晰玻璃跳过模糊采样，模糊与色散应在目标设备上评估。
- 地形每层独立提供颜色、法线和 ORMH。启用法线阴影时，另用 UV0 法线图计算自阴影。Bakery 顶点光照占用顶点色时，请提供权重图。
- 已在 Unity 2022.3.22f1、VRChat Worlds SDK 3.10.6 的空白工程中检查四款 Shader 的主通道。测试覆盖无插件、仅 Light Volumes 3.0.1、仅 LTCGI 1.7.4 和两者同时安装。尚未验证 VRChat 客户端双眼显示与目标显卡的帧时间。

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
