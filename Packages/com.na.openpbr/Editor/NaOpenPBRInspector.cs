using System;
using System.Collections.Generic;
using System.Linq;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;
using NaOpenPBR.Editor;

public partial class NaOpenPBRShaderGUI
{
    private float panelWidth = 350;
    private bool dark;
    private GUIStyle title, middle, muted, heading, card, hint, placeholder;
    private readonly Dictionary<string, bool> folds = new Dictionary<string, bool>();
    private static Color RGB(int rgb) => new Color32((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb, 255);
    private Color Ink => RGB(dark ? 0xE0E2E5 : 0x22262B);
    private Color Quiet => RGB(dark ? 0xB6BBC1 : 0x4B5056);
    private Color SurfaceColor => RGB(dark ? 0x37383A : 0xDEDFE0);
    private Color HeadColor => RGB(dark ? 0x2E3032 : 0xCCCED0);
    private Color Hover => RGB(dark ? 0x414447 : 0xBEC4C9);
    private Color Selected => RGB(dark ? 0x475462 : 0xAFBFCE);
    private Color Underline => RGB(dark ? 0x96AEC5 : 0x445F77);

    private static GUIStyle TextStyle(int size, Color color, bool bold, TextAnchor anchor)
    {
        var style = new GUIStyle(EditorStyles.label) {
            fontSize = size, fontStyle = bold ? FontStyle.Bold : FontStyle.Normal,
            alignment = anchor, clipping = TextClipping.Clip, padding = new RectOffset(), margin = new RectOffset()
        };
        style.normal.textColor = style.hover.textColor = style.active.textColor = color;
        return style;
    }

    private void EnsureStyles()
    {
        if (title != null && dark == EditorGUIUtility.isProSkin) return;
        dark = EditorGUIUtility.isProSkin;
        title = TextStyle(14, Ink, true, TextAnchor.MiddleLeft);
        placeholder = TextStyle(11, RGB(dark ? 0xA0A5AA : 0x61656A), false, TextAnchor.MiddleLeft);
        heading = TextStyle(12, Ink, true, TextAnchor.MiddleLeft);
        middle = TextStyle(11, Ink, false, TextAnchor.MiddleCenter);
        muted = TextStyle(11, Quiet, false, TextAnchor.MiddleCenter);
        hint = TextStyle(11, Quiet, false, TextAnchor.UpperLeft);
        hint.wordWrap = true;
        card = new GUIStyle { padding = new RectOffset(8, 8, 0, 0) };
    }

    private static Rect Row(float height) => EditorGUILayout.GetControlRect(false, height);
    private static Rect Part(Rect r, float left, float width) => new Rect(r.x + left, r.y, Mathf.Max(0, width), r.height);
    private static void Paint(Rect r, Color color)
    {
        if (Event.current.type == EventType.Repaint) EditorGUI.DrawRect(r, color);
    }

    private enum ButtonKind { Segment, Tool, Tab }

    private bool Button(Rect rect, string label, bool active = false, string tooltip = "", ButtonKind kind = ButtonKind.Segment)
    {
        bool hover = rect.Contains(Event.current.mousePosition);
        if (kind == ButtonKind.Segment) Paint(rect, active ? Selected : hover ? Hover : HeadColor);
        else if (hover) Paint(rect, Hover);
        EditorGUIUtility.AddCursorRect(rect, MouseCursor.Link);
        bool click = GUI.Button(rect, new GUIContent("", tooltip), GUIStyle.none);
        GUI.Label(rect, label, active || hover ? middle : muted);
        if (active && kind == ButtonKind.Tab) Paint(new Rect(rect.x, rect.yMax - 2, rect.width, 2), Underline);
        return click;
    }

    private string[] BlendNames()
    {
        if (language == Language.English) return NaOpenPBRMaterialSync.BlendLabels;
        return language == Language.Chinese ? new[] { "不透明", "裁切", "淡出", "玻璃 · 预乘" }
                                            : new[] { "不透明", "カットアウト", "フェード", "ガラス · 乗算済" };
    }

    private void Header()
    {
        Rect top = Row(30);
        if (Event.current.type == EventType.Repaint) panelWidth = top.width;
        // Keep the controls on one line even when the Inspector is docked narrowly.
        Rect tools = Part(top, top.width - 26, 26);
        Rect lang = Part(top, top.width - 82, 56);
        float presetWidth = Mathf.Clamp(top.width - 166, 56, 84);
        Rect preset = Part(top, top.width - 82 - presetWidth, presetWidth);
        var blend = Property("_BlendMode");
        string mode = blend == null || blend.hasMixedValue ? T("Mixed", "混合", "混在") :
            BlendNames()[Mathf.Clamp((int)blend.floatValue, 0, 3)];
        string info = materials.Length > 1 ? materials.Length + T(" materials", " 个材质", " 個のマテリアル") :
                      materials[0].shader.name;
        Rect nameRect = Part(top, 6, preset.x - top.x - 6);
        GUI.Label(nameRect, new GUIContent("NaPBR", info + "\n" + mode), title);
        if (materials.Length > 1 && nameRect.width > 74)
            GUI.Label(Part(nameRect, 51, 30), new GUIContent("(" + materials.Length + ")", info), muted);
        string presetTitle = presetWidth < 72 ? T("Preset ▾", "预设 ▾", "設定 ▾") : T("Presets  ▾", "材质预设  ▾", "プリセット ▾");
        if (Button(preset, presetTitle, tooltip: T("Keeps assigned textures", "保留已有贴图", "テクスチャを保持"),
                   kind: ButtonKind.Tool)) Presets(preset);
        if (Button(lang, T("EN  ▾", "中文  ▾", "日本語 ▾"), false, "Language / 语言 / 言語", ButtonKind.Tool))
        {
            var menu = new GenericMenu();
            foreach (Language value in Enum.GetValues(typeof(Language)))
            {
                var name = new[] {"English", "简体中文", "日本語"}[(int)value];
                menu.AddItem(new GUIContent(name), language == value, () => {
                    language = value;
                    EditorPrefs.SetInt(Pref + "Language", (int)value);
                    if (editor) editor.Repaint();
                });
            }
            menu.DropDown(lang);
        }

        if (Button(tools, "•••", false, T("Material tools", "材质工具", "ツール"), ButtonKind.Tool))
        {
            var menu = new GenericMenu();
            menu.AddItem(new GUIContent(T("Migrate materials…", "迁移材质…", "マテリアル移行…")), false, NaOpenPBRMigrator.OpenFromInspector);
            menu.AddItem(new GUIContent(T("Check material", "检查当前材质", "マテリアルを確認")), false, () => {
                page = Page.Check; query = ""; if (editor) editor.Repaint();
            });
            menu.DropDown(tools);
        }
        Rect bar = Row(22);
        float segment = Mathf.Min(54, Mathf.Floor(bar.width * .18f));
        for (int i = 0; i < 2; ++i)
        {
            if (Button(Part(bar, bar.width - (2-i)*segment, segment - 1),
                i == 0 ? T("Simple", "精简", "簡易") : T("Full", "完整", "詳細"), full == (i == 1)))
            {
                full = i == 1;
                EditorPrefs.SetBool(Pref + "Full", full);
                GUI.FocusControl(null);
            }
        }

        Rect search = Part(bar, 0, bar.width - segment * 2 - 6);
        search.y += 2;
        search.height = 18;
        GUI.SetNextControlName(Pref + "Search");
        if (Event.current.type == EventType.KeyDown && Event.current.keyCode == KeyCode.Escape &&
            GUI.GetNameOfFocusedControl() == Pref + "Search")
        {
            query = ""; GUI.FocusControl(null); Event.current.Use();
        }
        Rect input = Part(search, 0, query.Length == 0 ? search.width : search.width - 24);
        query = EditorGUI.TextField(input, query, EditorStyles.toolbarSearchField);
        if (query.Length == 0 && GUI.GetNameOfFocusedControl() != Pref + "Search")
            GUI.Label(Part(input, 18, input.width-21), T("Search parameters", "搜索参数", "パラメータ検索"), placeholder);
        if (query.Length > 0 && Button(Part(search, search.width-23, 23), "×")) { query = ""; GUI.FocusControl(null); }

        string[] tabs = { T("Surface", "表面", "表面"), T("Layers", "材质层", "レイヤー"),
                          T("World", "世界光照", "照明"), T("Check", "检查", "診断") };
        Rect strip = Row(27);
        float w = strip.width / tabs.Length;
        for (int i = 0; i < tabs.Length; i++)
            if (Button(Part(strip, i*w, w), tabs[i], page == (Page)i && string.IsNullOrWhiteSpace(query),
                       kind: ButtonKind.Tab))
            {
                page = (Page)i;
                query = "";
                GUI.FocusControl(null);
            }
    }

    private void Presets(Rect anchor)
    {
        var menu = new GenericMenu();
        var selection = materials;
        menu.AddDisabledItem(new GUIContent(T("Keep textures · replace layer settings", "保留贴图，替换参数和材质层", "マップを保持しレイヤーを置換")));
        menu.AddSeparator("");
        for (int i = 0; i < NaOpenPBRPresets.All.Count; ++i)
        {
            int index = i;
            var preset = NaOpenPBRPresets.All[i];
            bool switches = selection.Any(m => NaOpenPBRPresets.TargetShader(m.shader.name, preset) != m.shader.name);
            var text = new GUIContent(PresetTitle(preset.Name) + (switches ? "   → Refraction" : ""), preset.Name);
            if (!selection.All(m => NaOpenPBRPresets.SupportsPreset(m.shader.name, preset))) menu.AddDisabledItem(text);
            else menu.AddItem(text, false, () => {
                if (selection.Any(m => !m)) return;
                if (switches && !EditorUtility.DisplayDialog("NaPBR",
                    T("Switch to Refraction and apply this preset?", "切换到折射着色器并应用此预设？", "屈折シェーダーに切り替えますか？"),
                    T("Apply", "应用", "適用"), T("Cancel", "取消", "キャンセル"))) return;
                NaOpenPBRPresets.Apply(selection, index);
                if (editor) editor.PropertiesChanged();
            });
        }
        menu.DropDown(anchor);
    }

    private string PresetTitle(string name)
    {
        string key = name.Split('(')[0].Trim();
        string en = name.Replace(" / ", " ∕ ");
        switch (key)
        {
            case "Matte Plaster": return T(en, "哑光灰泥", "マットな漆喰");
            case "Physical Copper": return T(en, "金属铜", "銅");
            case "Brushed Gold": return T(en, "拉丝黄金", "ヘアラインゴールド");
            case "Metallic Car Paint": return T(en, "金属车漆", "メタリック塗装");
            case "Lacquered Walnut Wood": return T(en, "清漆胡桃木", "ウォールナット");
            case "Wet Asphalt": return T(en, "湿沥青", "濡れたアスファルト");
            case "Crimson Velvet": return T(en, "绯红丝绒", "深紅のベルベット");
            case "Iridescent Soap / Oil": return T(en, "虹彩薄膜", "虹色の薄膜");
            case "Clear Glass": return T(en, "透明玻璃", "透明ガラス");
            case "Dispersive Crystal": return T(en, "色散水晶", "分散クリスタル");
            case "Avatar Skin": return T(en, "角色皮肤", "肌");
            case "Translucent Jade": return T(en, "半透明玉石", "半透明の翡翠");
            default: return en;
        }
    }

    private void Note(string text)
    {
        GUILayout.Space(2);
        EditorGUILayout.LabelField(text, hint);
        GUILayout.Space(2);
    }

    private GUIContent Content(MaterialProperty p) => new GUIContent(Caption(p.name), p.displayName + "\n" + p.name);

    private void ToggleGroup(string titleText, string name, Action body, bool defaultOpen = false)
    {
        var p = Property(name);
        if (p == null) return;
        Group(language == Language.English ? titleText : Caption(name), body, defaultOpen || On(name), name);
    }

    private void Group(string label, Action body, bool defaultOpen = false, string toggle = null, string id = null)
    {
        var p = toggle == null ? null : Property(toggle);
        string key = toggle ?? id ?? label;
        bool open = folds.TryGetValue(key, out var current) ? current : defaultOpen;
        bool mixed = p != null && p.hasMixedValue;
        bool enabled = p == null || mixed || p.floatValue > .5f;
        GUILayout.Space(3);
        Rect outer = EditorGUILayout.BeginVertical(card);
        Paint(outer, SurfaceColor);
        try
        {
            Rect head = Row(28);
            head.xMin -= 8; head.xMax += 8;
            Paint(head, HeadColor);
            Rect fold = Part(head, 0, head.width - (p == null ? 0 : 52));
            EditorGUIUtility.AddCursorRect(fold, MouseCursor.Link);
            if (GUI.Button(fold, GUIContent.none, GUIStyle.none))
            {
                folds[key] = open = !open;
                GUI.FocusControl(null);
            }
            GUI.Label(Part(fold, 4, 18), open ? "▾" : "▸", middle);
            GUI.Label(Part(fold, 24, fold.width-24), label, heading);
            if (p != null)
            {
                Rect switchRect = new Rect(head.xMax-47, head.y+4, 42, 20);
                if (Button(switchRect, mixed ? "—" : enabled ? "ON" : "OFF", enabled && !mixed, p.displayName))
                {
                    bool next = mixed || !enabled;
                    SetValue(toggle, next ? 1 : 0);
                    folds[key] = open = enabled = next;
                }
            }
            if (!open) return;
            GUILayout.Space(4);
            using (new EditorGUI.DisabledScope(!enabled))
            {
                body();
                if (toggle != null && enabled) OfferAmount(toggle);
            }
            GUILayout.Space(6);
        }
        finally { EditorGUILayout.EndVertical(); }
    }

    private void MapStrip(params string[] names)
    {
        Rect row = Row(87);
        float w = row.width / names.Length;
        for (int i = 0; i < names.Length; i++)
        {
            var p = Property(names[i]);
            if (p == null) continue;
            float cx = row.x + w * (i+.5f);
            float size = Mathf.Min(62, w-7);
            Rect field = new Rect(cx - size*.5f, row.y+1, size, size);
            bool isNormal = p.name == "_BumpMap";
            var normal = isNormal ? Property("_NormalMap") : null;
            using (new Mixed(p.hasMixedValue))
            {
                EditorGUI.BeginChangeCheck();
                MaterialEditor.BeginProperty(field, p);
                Texture value;
                try { value = EditorGUI.ObjectField(field, p.textureValue, typeof(Texture2D), false) as Texture; }
                finally { MaterialEditor.EndProperty(); }
                if (EditorGUI.EndChangeCheck())
                {
                    editor.RegisterPropertyChangeUndo(p.displayName);
                    p.textureValue = value;
                    if (normal != null) normal.floatValue = value ? 1 : 0;
                    shaderPropertiesChanged = true;
                }
            }
            Rect name = new Rect(cx-w*.5f, row.y+65, w, 20);
            if (normal == null) GUI.Label(name, Content(p), middle);
            else
            {
                using (new Mixed(normal.hasMixedValue))
                {
                    var content = Content(p);
                    float bound = Mathf.Min(w, middle.CalcSize(content).x + 19);
                    Rect check = Part(name, (w-bound)/2, bound);
                    EditorGUI.BeginChangeCheck();
                    bool next = EditorGUI.ToggleLeft(check, content, normal.floatValue > .5f, EditorStyles.miniLabel);
                    if (EditorGUI.EndChangeCheck()) SetValue(normal.name, next ? 1 : 0);
                }
            }
        }
    }

    private static readonly ColorWriteMask[] Channels = {
        ColorWriteMask.Red, ColorWriteMask.Green, ColorWriteMask.Blue, ColorWriteMask.Alpha
    };

    private void ChannelStrip()
    {
        var map = Property("_ORMMap");
        var layout = Property("_ORMChannelPreset");
        if (map == null || layout == null) return;
        if (layout.hasMixedValue || map.hasMixedValue)
        {
            Note(T("Mixed maps or layouts. Select one material to preview.", "贴图或布局不同，单选材质可查看通道。", "レイアウトまたはマップが異なります。"));
            return;
        }
        int mode = Mathf.Clamp((int)layout.floatValue, 0, 3);
        string ao = T("AO", "遮蔽", "遮蔽"), rough = T("Rough", "粗糙", "粗さ"), smooth = T("Smooth", "光滑", "滑らか");
        string metal = T("Metal", "金属", "金属"), emit = T("Emit", "发光", "発光"), detail = T("Detail", "细节", "詳細");
        string[] labels = mode == 0 ? new[] {ao, rough, metal, "—"} : new[] {metal, ao, mode == 1 ? emit : detail, smooth};
        if (mode == 3)
        {
            string[] names = { "_AOChannel", "_RoughnessChannel", "_MetallicChannel", "_EmissionMaskChannel", "_DetailMaskChannel" };
            if (names.Any(n => Property(n).hasMixedValue) || Property("_RoughnessInvert").hasMixedValue)
            {
                Note(T("Mixed channel settings", "所选材质通道设置不同", "チャンネル設定が異なります")); return;
            }
            string[] uses = { ao, On("_RoughnessInvert") ? smooth : rough, metal, emit, detail };
            for (int i = 0; i < 4; ++i)
            {
                string used = string.Join(" / ", uses.Where((u, k) => (int)Property(names[k]).floatValue == i));
                labels[i] = used.Length > 0 ? used : "—";
            }
        }
        var tex = map.textureValue;
        Rect row = Row(tex ? 74 : 24);
        float w = row.width/4;
        for (int i = 0; i < 4; ++i)
        {
            float size = Mathf.Min(48, w - 4);
            Rect r = new Rect(row.x + w*i, row.yMax-21, w, 20);
            if (tex && Event.current.type == EventType.Repaint)
                EditorGUI.DrawPreviewTexture(new Rect(r.center.x-size/2, row.y+1, size, size),
                    tex, null, ScaleMode.ScaleToFit, 0, 0, Channels[i]);
            string name = "RGBA"[i] + "  " + labels[i];
            string text = middle.CalcSize(new GUIContent(name)).x > w ? "RGBA"[i] + "  …" : name;
            if (tex)
            {
                Rect target = new Rect(r.x, row.y, w, row.height);
                EditorGUIUtility.AddCursorRect(target, MouseCursor.Zoom);
                if (GUI.Button(target, new GUIContent("", name), GUIStyle.none)) previewChannel = previewChannel == i ? -1 : i;
                if (previewChannel == i) Paint(new Rect(r.x+3, r.yMax, w-6, 2), Underline);
            }
            GUI.Label(r, new GUIContent(text, name), middle);
        }
        if (tex && previewChannel >= 0)
        {
            Rect preview = Row(152);
            Paint(preview, HeadColor);
            if (Event.current.type == EventType.Repaint)
                EditorGUI.DrawPreviewTexture(preview, tex, null, ScaleMode.ScaleToFit, 0, 0, Channels[previewChannel]);
            if (GUI.Button(preview, GUIContent.none, GUIStyle.none)) previewChannel = -1;
            else Note("RGBA"[previewChannel] + "  ·  " + labels[previewChannel] + "     " + tex.width + " × " + tex.height);
        }
        if (mode == 3 && labels.Any(v => v.Contains("/")))
            Note(string.Join("     ", labels.Select((l, i) => "RGBA"[i] + "  " + l)));
    }

    private void SearchResults()
    {
        string token = query.Trim();
        int hits = 0;
        bool unavailable = false;
        Group(T("All settings", "全部参数", "すべての設定"), () => {
            foreach (var p in properties)
            {
                if (p == null || !Labels.ContainsKey(p.name) || !Matches(p, token) || Property(p.name) == null) continue;
                if (Terrain && NaShaderCapabilities.TerrainUsesLayerInstead(p.name)) continue;
                bool ready = packages.IsAvailable(p.name);
                unavailable |= !ready;
                using (new EditorGUI.DisabledScope(!ready)) Field(p);
                ++hits;
            }
            if (Property("_Transmission") != null && (Contains("GrabPass", token) || Contains("屏幕抓取", token) || Contains("画面取得", token)))
            {
                Grab(); ++hits;
            }
            if (unavailable)
                Note(T("Some lighting settings are unavailable. Check the World tab.",
                    "部分光照插件未就绪，请到「世界光照」检查。", "一部の照明設定は利用できません。ワールド照明を確認してください。"));
            Note(hits == 0 ? T("No matching material settings.", "当前着色器没有匹配的参数。", "一致する設定はありません。") :
                T("Search includes inactive layers. Editing values does not enable them.", "含未启用层的参数。修改数值不会自动启用对应材质层。", "無効なレイヤーの値も含みます。"));
        }, true, id: "Search");
    }

    private void Integration(string name, bool ready, Action body)
    {
        if (Property(name) == null) return;
        if (ready) ToggleGroup(Caption(name), name, body);
        else
        {
            Rect r = Row(30); Paint(r, HeadColor);
            GUI.Label(Part(r, 10, r.width-88), Caption(name), heading);
            GUI.Label(Part(r, r.width-79, 76), T("Unavailable", "未就绪", "利用不可"), muted);
        }
    }

    private void LightingWarnings()
    {
        if (packages.OutOfSync)
            EditorGUILayout.HelpBox(T("Optional headers are out of sync. Check that the local package is writable.",
                "光照接口未同步。请检查本地 NaPBR 包是否可写。", "連携ファイルが未同期です。ローカルパッケージへの書き込みを確認してください。"), MessageType.Warning);
        if (!packages.HasLTCGI && (On("_LTCGI") || On("_LTCGICoat")))
            MissingPackage("LTCGI", "_LTCGI", "_LTCGICoat");
        if (!packages.HasVRCLV && On("_VRCLV")) MissingPackage("Light Volumes", "_VRCLV");
    }

    private void MissingPackage(string label, params string[] names)
    {
        EditorGUILayout.HelpBox(label + T(" is requested but its shader headers are not active.",
            " 已勾选，但接口未生效。", " は有効ですがシェーダー連携は未設定です。"), MessageType.Warning);
        if (GUILayout.Button(T("Turn off ", "关闭 ", "無効にする ") + label))
        {
            NaOpenPBRMaterialSync.Edit(materials, "Disable missing lighting package", m => {
                foreach (string name in names) NaOpenPBRMaterialSync.Write(m, name, 0);
            });
            editor.PropertiesChanged();
        }
    }

    private int previewChannel = -1;
    private int[] inspectedIds;
    private Renderer[] receivers;
    private int baked, probes, reflections, volumeManagers, ltcControllers;

    // Keep the editor assembly independent of the two optional Udon packages.
    private static int ActiveComponents(string fullName)
    {
        Type type = TypeCache.GetTypesDerivedFrom<MonoBehaviour>().FirstOrDefault(t => t.FullName == fullName);
        if (type == null) return 0;
        return UnityEngine.Object.FindObjectsByType(type, FindObjectsInactive.Exclude, FindObjectsSortMode.None)
            .OfType<Behaviour>().Count(b => b.isActiveAndEnabled && b.gameObject.scene.isLoaded);
    }

    private void ScanScene()
    {
        inspectedIds = materials.Select(m => m.GetInstanceID()).ToArray();
        var selected = new HashSet<Material>(materials);
        receivers = UnityEngine.Object.FindObjectsByType<Renderer>(FindObjectsInactive.Exclude, FindObjectsSortMode.None)
            .Where(r => r.enabled && r.gameObject.scene.isLoaded && r.sharedMaterials.Any(selected.Contains)).ToArray();
        int count = LightmapSettings.lightmaps.Length;
        bool HasMap(Renderer r) => r.lightmapIndex >= 0 && r.lightmapIndex < count;
        baked = receivers.Count(HasMap);
        probes = receivers.Count(r => !HasMap(r) && r.lightProbeUsage != LightProbeUsage.Off);
        reflections = receivers.Count(r => r.reflectionProbeUsage != ReflectionProbeUsage.Off);
        volumeManagers = ActiveComponents("VRCLightVolumes.LightVolumeManager");
        ltcControllers = ActiveComponents("pi.LTCGI.LTCGI_Controller");
    }

    private void SceneUsage()
    {
        Group(T("Scene usage", "场景引用", "シーンでの使用"), () => {
            if (GUILayout.Button(T("Scan loaded scenes", "检查已加载场景", "シーンを調べる"), GUILayout.Height(24)))
                ScanScene();
            if (receivers == null || !inspectedIds.SequenceEqual(materials.Select(m => m.GetInstanceID()))) return;
            void Count(string name, int n)
            {
                Rect row = Row(20);
                GUI.Label(Part(row, 0, row.width-44), name, EditorStyles.label);
                GUI.Label(Part(row, row.width-44, 44), n.ToString(), heading);
            }
            Count(T("Active renderers", "启用的渲染器", "使用中のレンダラー"), receivers.Length);
            Count(T("Lightmapped", "使用光照贴图", "ライトマップ"), baked);
            Count(T("Probe mode without lightmap", "未烘贴图且启用光照探针", "ライトプローブ設定あり"), probes);
            Count(T("Reflection probe mode", "启用反射探针", "反射プローブ設定あり"), reflections);
            Count("Light Volume Manager", volumeManagers);
            Count("LTCGI Controller", ltcControllers);
            if (receivers.Length > 0 && receivers[0] &&
                GUILayout.Button(T("Locate first object", "定位首个引用物件", "最初のオブジェクトを表示")))
                EditorGUIUtility.PingObject(receivers[0].gameObject);
            Note(T("Snapshot of enabled renderers and controllers. Rescan after scene changes.",
                   "仅记录检查时已启用的渲染器与控制器。场景改动后请重新检查。",
                   "シーン変更後は再度確認してください。"));
        }, true, id: "Scene");
    }

    private static readonly Dictionary<string, string> Amounts = new Dictionary<string, string> {
        ["_Coat"] = "_CoatWeight", ["_ThinFilm"] = "_ThinFilmWeight", ["_Wetness"] = "_WetnessAmount",
        ["_Anisotropy"] = "_SpecularAnisotropy", ["_Glint"] = "_GlintWeight", ["_Emission"] = "_EmissionLuminance",
        ["_Subsurface"] = "_SubsurfaceWeight", ["_Transmission"] = "_TransmissionWeight", ["_Fuzz"] = "_FuzzWeight",
        ["_Detail"] = "_DetailWeight"
    };

    private bool ZeroAmount(Material m, string layer, string amount) =>
        NaOpenPBRMaterialSync.Read(m, layer) > .5f && NaOpenPBRMaterialSync.Has(m, amount) &&
        NaOpenPBRMaterialSync.Read(m, amount) == 0;

    private void OfferAmount(string layer)
    {
        if (!Amounts.TryGetValue(layer, out string amount) || !materials.Any(m => ZeroAmount(m, layer, amount))) return;
        string prompt = Caption(amount) + T(" is zero · Set to 0.5", "为零 · 设为 0.5", " が 0 · 0.5 に設定");
        if (materials.Length > 1)
            Note(T("Only enabled layers with zero weight will change.", "只改已启用且强度为零的材质层。", "有効で値が 0 のものだけを変更します。"));
        if (GUILayout.Button(prompt))
        {
            var subset = materials.Where(m => ZeroAmount(m, layer, amount)).ToArray();
            NaOpenPBRMaterialSync.Edit(subset, "Set " + amount, m => NaOpenPBRMaterialSync.Write(m, amount, .5f));
            editor.PropertiesChanged();
        }
    }

    private void Diagnostics()
    {
        Group(T("Material checks", "材质检查", "マテリアル診断"), () => {
            int problems = 0;
            void Warn(string message, Texture texture = null)
            {
                ++problems;
                EditorGUILayout.HelpBox(message, MessageType.Warning);
                if (texture && GUILayout.Button(T("Locate texture", "在项目中定位贴图", "テクスチャを表示") + "  ·  " + texture.name))
                    EditorGUIUtility.PingObject(texture);
            }
            var checkedTextures = new HashSet<(Texture, bool)>();
            foreach (var pair in Amounts)
                if (materials.Any(m => ZeroAmount(m, pair.Key, pair.Value)))
                    Warn(Caption(pair.Key) + T(" · Enabled with zero weight.", " · 已启用，但强度为零。", " · 有効ですが強度が 0 です。"));
            foreach (var m in materials)
            {
                bool Active(string key) => NaOpenPBRMaterialSync.Read(m, key) > .5f;
                void Inspect(string name, bool normal)
                {
                    if (!NaOpenPBRMaterialSync.Has(m, name)) return;
                    var tex = m.GetTexture(name);
                    if (!tex || !checkedTextures.Add((tex, normal))) return;
                    var path = AssetDatabase.GetAssetPath(tex);
                    if (string.IsNullOrEmpty(path) || !(AssetImporter.GetAtPath(path) is TextureImporter importer)) return;
                    if (normal && importer.textureType != TextureImporterType.NormalMap)
                        Warn(Caption(name) + T(" · Import as Normal map.", " · 导入类型应设为 Normal map。", " · Normal map として読み込んでください。"), tex);
                    if (!normal && importer.sRGBTexture)
                        Warn(Caption(name) + T(" · Disable sRGB for this data map.", " · 数据贴图应关闭 sRGB，调整前请检查其他引用。", " · データマップの sRGB をオフにしてください。"), tex);
                }
                bool terrain = m.shader.name == NaShaderCapabilities.Terrain;
                if (!terrain) Inspect("_ORMMap", false);
                if ((!terrain && Active("_NormalMap")) || Active("_NormalMapShadows")) Inspect("_BumpMap", true);
                if (terrain && Active("_NormalMapShadows") && !m.GetTexture("_BumpMap"))
                    Warn(m.name + T(" · Normal shadows need a UV0 normal map.", " · 法线阴影需要 UV0 法线贴图。", " · 法線の影には UV0 法線マップが必要です。"));
                if (Active("_CoatNormal")) Inspect("_CoatNormalMap", true);
                if (Active("_Detail")) { Inspect("_DetailNormal", true); Inspect("_DetailORM", false); }
                if (Active("_Transmission") || Active("_Subsurface")) Inspect("_ThicknessMap", false);
                if (Active("_Transmission") && !Grabbing(m))
                    Warn(m.name + T(" · Transmission needs GrabPass.", " · 透射已开，屏幕抓取被关闭。", " · 屈折には画面取得が必要です。"));
                if (Active("_Transmission") && NaOpenPBRMaterialSync.Read(m, "_RefractionThickness") <= 0)
                    Warn(m.name + T(" · Zero thickness gives no refraction offset.", " · 厚度为零，画面没有折射偏移。", " · 厚さがゼロのため屈折変位がありません。"));
            }
            if (problems == 0)
                Note(T("No issues detected in the settings checked here.",
                     "已检查贴图导入、材质层强度与折射设置，未发现常见问题。",
                     "確認できたテクスチャ設定と屈折設定に問題は見つかりません。"));
            LightingWarnings();
        }, true, id: "Audit");
        Group(T("Enabled features", "已勾选的渲染功能", "有効な描画機能"), () => {
            var list = new List<string>();
            if (Property("_Transmission") != null && materials.Any(Grabbing)) list.Add("GrabPass");
            foreach (string name in new[] { "_NormalMap", "_Anisotropy", "_Coat", "_CoatNormal", "_Subsurface", "_ThinFilm",
                "_Fuzz", "_Glint", "_Parallax", "_Detail", "_Wetness", "_Emission", "_LightmapSpecular", "_VRCLV", "_LTCGI",
                "_LTCGICoat", "_Transmission", "_Dispersion" })
                if (On(name)) list.Add(Caption(name));
            Note(list.Count == 0 ? T("Base shading only", "仅基础着色", "ベースのみ") : string.Join("    /    ", list));
            if (materials.Any(m => NaOpenPBRMaterialSync.Read(m, "_Transmission") > .5f && Grabbing(m)))
                Note(T("Screen refraction reads a copy of the scene. Blur and dispersion add sampling work.",
                       "屏幕折射需要读取场景副本，模糊和色散会增加采样开销。", "画面屈折はシーンのコピーを読み取ります。ぼかしと分散で負荷が増えます。"));
            Note(T("Requested features across the selection. Profile the scene for GPU cost.",
                   "列出所选材质请求的功能。实际生效情况和耗时需在场景中测量。", "選択中の設定一覧です。実行時の負荷はシーンで測定してください。"));
        }, true, id: "Features");
    }
}
