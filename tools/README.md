# NaPBR 开发与验证

Unity 使用仓库中的 [com.na.openpbr](../Packages/com.na.openpbr)。本目录仅用于重建查找表、拟合清漆模型和运行验证。以下命令从仓库根目录执行。

## 离线检查

需要 Python 3.10 或更高版本。生成查找表与重新拟合需要 NumPy。只检查现有查找表可用 `--verify-only`，去掉该参数会重新生成三张 EXR 和对应的导入设置。

```powershell
python tools/generate_luts.py --verify-only
python tools/verify_bsdf.py
python tools/fit_coat_transport.py --validate
```

- **GGX** · 128 × 128 浮点表。按视角和粗糙度采样可见法线分布，存放拆分积分及 F82 补偿所需的系数。
- **Fuzz** · 32 × 32 半精度表。生成器会校验原始拟合数据的 SHA-256。数据来源和转换见[第三方声明](../Packages/com.na.openpbr/Third%20Party%20Notices.md)。
- **SSS** · 128 × 128 半精度表。对扩散剖面数值积分，验证平面极限和积分收敛性。
- **Coat** · 拟合脚本只打印系数和误差。修改系数后，重新检查白炉测试及掠射角的表现。

## Windows 编译与渲染检查

本项目使用 Unity 2022.3.22f1 的编译器及内置头文件、.NET、Windows SDK 的 FXC 和 MinGW-w64 g++。将下方路径换成本机 Unity Editor 的 Data 目录。

```powershell
$data = 'C:/Program Files/Unity/Hub/Editor/2022.3.22f1/Editor/Data'
python tools/verify_editor.py --unity-data "$data"
python tools/verify_lighting.py --warp
python tools/verify_shaders.py --unity "$data/CGIncludes"
```

| 检查 | 覆盖内容 |
| --- | --- |
| `verify_editor.py` | 编译编辑器程序集，检查材质预设、迁移、插件检测、搜索、混合状态、变体裁剪、属性声明和资源 GUID |
| `verify_lighting.py` | 模拟光照接口，核对烘焙系数、遮蔽和面光源计算。加 `--warp` 会执行 Direct3D 软件光栅测试 |
| `verify_shaders.py` | 编译四个 Shader 的前向主光、附加光、投影和烘焙通道，并执行像素回读。会分别检查无插件、真实接口和模拟接口 |

`verify_shaders.py` 默认临时获取 [脚本固定版本的头文件](verify_lighting.py)。离线时加 `--vendor-headers <目录>`，将 Light Volumes 和 LTCGI 的全部 `.cginc` 平铺到同一目录。Unity 的 CGIncludes 仍由 `--unity` 指定。单独执行 `verify_lighting.py` 时，只有传入 `--real-headers` 才会下载头文件。

## Unity 导入检查

在使用 Linear 颜色空间的独立测试工程中安装 NaPBR，再将 [NaPBRSmoke.cs](NaPBRSmoke.cs) 复制到 `Assets/Editor`。首次导入、脚本编译以及可选光照接口同步完成后，关闭该测试工程，用 Unity 批处理执行 `-batchmode -force-d3d11 -projectPath <工程路径> -executeMethod NaPBRSmoke.Run -logFile <日志路径>`。测试脚本自行退出。

分别测试无插件、仅 Light Volumes、仅 LTCGI 和同时安装。对照日志中的插件状态以及四条 `NAPBR OK`。这一步检查材质属性、关键字和主通道绑定。发布前还需要在 VRChat PC 客户端和头显中检查双眼折射、镜面、透明排序与实际帧时间。
