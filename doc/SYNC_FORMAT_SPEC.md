# Venera 多端数据同步格式规范 v1

本文档定义 APP（iOS/Android/Win/macOS/Linux）与 Web 端之间 WebDAV 同步的数据格式、内容和规则。
所有平台实现必须遵守本规范，以确保多端数据互通。

---

## 1. 备份文件命名

格式: `{daysSinceEpoch}-{dataVersion}.{platform}.venera`

- `daysSinceEpoch`: `Date.now() / 86400000` 取整
- `dataVersion`: 递增整数，每次上传 +1
- `platform`: `ios` | `android` | `win` | `macos` | `linux` | `web`
- 兼容旧格式: `{daysSinceEpoch}-{version}.venera`（无平台标识，视为 legacy 组）

特殊文件: `latest.venera` — 最新备份的副本，不参与清理

---

## 2. 备份 ZIP 结构（必须包含的文件）

```
backup.venera (ZIP, compression=stored)
├── appdata.json          # 应用设置 + 搜索历史
├── history.db            # 阅读历史 SQLite
├── local_favorite.db     # 收藏夹 SQLite
├── data/venera.db        # 域数据库 SQLite（可选，不存在则跳过）
├── read_later.db         # 稍后阅读 SQLite（可选，不存在则跳过）
├── cookie.db             # Cookie SQLite（可选）
└── comic_source/         # 漫画源文件
    ├── xxx.js
    └── xxx.data
```

**硬性规定:**
- 所有平台导出时必须包含上述所有存在的文件
- 导入时缺失的文件跳过，不报错
- 漫画源目录统一使用 `comic_source/` 前缀

---

## 3. appdata.json 格式

```json
{
  "settings": { ... },
  "searchHistory": [...],
  "implicitData": { ... }
}
```

### 3.1 settings 同步规则

**不同步的设备特定字段 (_disableSync):**
```
proxy, authorizationRequired, customImageProcessing,
webdav, disableSyncFields, deviceId, followUpdatesFolder, dismissedHoliday,
updateRepoOwner, updateRepoName, updateUsePrivateRepo, updateRepoToken
```

- 上述字段在导入时跳过，保留本机值
- 节日彩蛋总开关 `holidayEffects` 随外观设置同步。关闭本次彩蛋的记录 `dismissedHoliday` 只保存在本机和手动完整备份中，导入旧快照或完整备份时保留本机的记录。
- 用户可通过 `disableSyncFields` 自定义额外不同步字段（逗号分隔）
- 新增设备特定字段时，必须同时加入 APP 和 Web 的 _disableSync 列表
- 图片翻译的 LLM 服务商列表（`imageTranslationProviders`，每项含 name/url/key/model）与当前选中项（`imageTranslationActiveProviderId`）整份同步（用户选择跨设备共用账户配置），随备份以明文保存 key。旧的单套配置键（`imageTranslationLlmUrl` / `imageTranslationLlmKey` / `imageTranslationLlmModel`）已迁移进列表，仅作旧版迁移来源保留

### 3.2 implicitData 同步规则

**同步的 implicitData keys:**
```
follow_update_task_history
```

- 仅上述 key 通过内嵌 `implicitData` 的外来/旧版备份参与合并（`syncImplicitDataKeys`）
- `sync_logs`, `webdavAutoSync`, `webServerDbImportSha256` 等为设备特定数据，不同步
- 新增需要同步的 implicitData key 时，必须加入 `syncImplicitDataKeys` 列表

**注意 — 本 App 的导出不内嵌 implicitData:** `appdata.json`（`Appdata.toJson`）只含 settings + searchHistory，implicitData 单独存于 `implicitData.json` 且不打包。因此需要同步的 implicitData 数据必须像 `sourceTypeRegistry`（`source_type_map.json`）那样显式序列化进备份 zip 再在导入时读回，加入 `syncImplicitDataKeys` 对本 App 自己的备份是空操作。

### 3.2.1 图片翻译数据同步规则

**翻译结果文本 → `image_translation.db`（合并）:**
- 独立数据库文件，表 `translated_page(cache_key, regions, time)`，`cache_key` 内嵌 `sourceLang>targetLang`/漫画/章节/图片
- 随备份 zip 整体传输，导入时 **合并**（`INSERT OR IGNORE`）：两设备翻译了不同章节则各自保留，同一页冲突时保留本机行
- 持久数据非缓存，不过期；仅用户手动「清除翻译结果」或按漫画/按章重新翻译时删除
- 命中即嵌字：reader / 预翻译发现某页在库中已有译文，直接渲染，跳过 OCR 与 LLM 请求（0 token）
- 渲染图仍在 `CacheManager`（可由 regions 重算，可被 LRU 清理），不进备份

**每漫画翻译偏好 → `image_translation_prefs.json`:**
- 序列化 implicitData 中的 `imageTranslationEnabledComics`（每漫画开关）、`imageTranslationComicLangs`（语言锁）、`imageTranslationComicGlossary`（各漫画词条快照）、`imageTranslationBlockedTerms`（各漫画屏蔽列表快照）及 `imageTranslationGlossaryGroups`（共用术语表），即 `ImageTranslationService.syncedPrefKeys`。
- `imageTranslationGlossaryGroups` 以组 ID 为键；每组包含 `members`（`cid@sourceKey` 列表）、`terms`（原文到译文的映射）、`blocked`（屏蔽原文列表），以及可选的 `sourceLang`、`targetLang`。创建共用关系时优先记录明确配置或检测锁中的原文语言；全员自动检测且尚无检测锁时，待首次确定语言再固定。语言未确定的漫画暂不发送共享词条；后续语言不兼容时暂停该漫画使用、学习和手动修改共用词条。有效共用组至少有两个成员，同一漫画不能同时属于多个组；组中的词条和屏蔽列表是成员共用的数据。
- 每份独立或共用术语表最多保存 10,000 条词条。备份保存完整词条，不使用 AI 请求的 80 条筛选上限裁剪持久数据。
- 同时保留旧版的两份平面快照，每个共用成员都有一份对应词条和屏蔽列表，供旧版本读取。没有组数据的旧备份按独立术语表恢复，不凭相同词条推断共用关系。旧版本仍有每份 80 条的上限，降级恢复大表可能被截断，应保留新版备份。
- 完整备份恢复时 **整体采用导入方的词条、屏蔽列表和组关系**（最新备份优先，与 searchHistory 同策略）；导入旧版平面快照时也会清除本机旧共用关系，避免恢复后的词条仍被原组覆盖。
- 仅翻译包导入时，**只补入本机缺失的漫画**；保留已存在漫画的词条、屏蔽列表和共用关系。导入的新漫画若属于本机已有的同 ID 共用组，沿用本机该组内容；否则保留新增漫画之间的导入方共用关系，不把已存在的漫画重新关联。
- 导出选中漫画时，通过 `forComics` 将平面快照和每组 `members` 与选择集合取交集；交集至少两本才保留该共用组及语言字段，单本只导出独立快照。不携带未选漫画的成员关系或其他术语表。
- 在 `implicitData.json` 恢复之后应用，避免外来备份同时携带两者时相互覆盖；保存后调用 `reloadSyncedPrefs()` 丢弃服务的懒加载缓存。
- 重译或删除页面翻译结果保留术语表及其关系。单独导出的 JSON/CSV/TSV/TXT 只传递词条（JSON 可附语言），不传递屏蔽列表或共用关系。外部术语表文件上限为 2 MiB（2,097,152 字节），此限制不适用于完整备份或翻译包。
- 每次实际 AI 请求（单页或多页分组）从本次原文筛出最多 80 条命中词条，按词条长度优先、同长度出现次数优先选取；未命中和未入选词条继续保留。匹配兼容 Unicode NFKC、大小写和中日韩字间空白，拉丁等文字按词边界匹配，且不跨 OCR 文本块拼接。自定义脚本接收相同筛选后的 `glossary`，公共谷歌翻译不使用术语表；这些请求级筛选不改变备份格式或保存内容。

共用组示例（下方组 ID 仅作示意）：

```json
{
  "imageTranslationGlossaryGroups": {
    "example-group-id": {
      "members": ["part1@source", "part2@source"],
      "sourceLang": "ja",
      "targetLang": "zh",
      "terms": {"まひろ": "真寻"},
      "blocked": ["不要学习的原文"]
    }
  }
}
```

### 3.3 searchHistory 同步规则

- 完整替换，以最新上传方为准

### 3.4 追更（Follow Updates）同步规则

**设计原则:** 各端可独立选择不同的追更文件夹，但追更检查产生的数据全端共享。

**同步项:**
- `local_favorite.db` 中所有文件夹表的追更相关列（`has_new_update`, `last_update_time`, `last_check_time`）→ 随数据库整体同步
- `follow_update_task_history`（implicitData）→ 同步

**不同步项:**
- `followUpdatesFolder` 设置 → 在 `_disableSync` 中，各端独立

**行为规范:**
1. 设备 A 选文件夹 "X" 做追更，检查出更新后写入 `local_favorite.db` 的 "X" 表
2. 同步后，设备 B 的 `local_favorite.db` 包含完整的 "X" 表数据（含追更状态）
3. 设备 B 选择文件夹 "X" 时，追更页面自动从 DB 加载已有数据（更新、未读、完结）
4. 各端追更检查结果互相累积，不会因为切换设备而丢失

**上传安全保护:**
- 上传前检查当前设备配置的追更文件夹表是否为空（`_isFollowFolderEmpty`）
- 如果配了追更文件夹但表内 0 条漫画，拦截上传，防止空数据覆盖远端

---

## 4. 数据库 Schema 规范

### 4.1 history.db

```sql
CREATE TABLE history (
  id TEXT,
  title TEXT,
  subtitle TEXT,
  cover TEXT,
  time INT,
  type INT,
  ep INT,
  page INT,
  readEpisode TEXT,
  max_page INT,
  chapter_group INT,
  PRIMARY KEY (id, type)
);
```

### 4.2 local_favorite.db

每个收藏夹文件夹对应一张表，表名为文件夹 ID。

**文件夹表列定义:**
```sql
id TEXT, name TEXT, author TEXT, type INT, tags TEXT,
cover_path TEXT, time TEXT, display_order INT,
translated_tags TEXT, source_key TEXT,
last_update_time TEXT, has_new_update INT, last_check_time INT
```

**folders 表:**
```sql
CREATE TABLE folders (
  folder_id TEXT PRIMARY KEY,
  folder_name TEXT,
  sort_order INT
);
```

### 4.3 read_later.db

```sql
CREATE TABLE read_later (
  id TEXT PRIMARY KEY,
  title TEXT,
  cover TEXT,
  type INT,
  source_key TEXT,
  time INT
);
```

### 4.4 cookie.db

```sql
CREATE TABLE cookies (
  name TEXT NOT NULL,
  value TEXT NOT NULL,
  domain TEXT NOT NULL,
  path TEXT,
  expires INTEGER,
  secure INTEGER,
  httpOnly INTEGER,
  PRIMARY KEY (name, domain, path)
);
```

**硬性规定:**
- 导入时如果目标数据库缺少列，必须先 ALTER TABLE 添加列
- 新增列时默认值为 NULL
- 不得删除已有列

---

## 5. 版本控制与冲突处理

### 5.1 dataVersion

- 每次上传前 `dataVersion++`
- 下载时比较远程 version 与本地 version
- 如果远程 version <= 本地 lastSyncTime，跳过下载（除非 force）

### 5.2 冲突规则

- 最后上传者胜出（last-write-wins）
- 不支持合并，完整覆盖
- 设备特定字段不受覆盖影响

---

## 6. 备份数量限制

- 每个平台最多保留 **10** 个备份文件
- 无平台标识的旧格式文件单独一组，也限 10 个
- 清理时按 daysSinceEpoch 降序排列，保留最新的 10 个
- `latest.venera` 不参与计数和清理

---

## 7. 各平台实现检查清单

| 检查项 | APP Native | APP Web | Web Server |
|--------|-----------|---------|------------|
| 导出 read_later.db | ✓ | N/A | ✓ |
| 导出 comic_source/ 前缀 | ✓ | ✓ | ✓ |
| appdata.json 含 implicitData | ✓ | ✓ | ✓ |
| 文件名含平台标识 | ✓ | ✓ | ✓ |
| 导入时 ALTER TABLE 补列 | ✓ | N/A | ✓ |
| _disableSync 列表一致 | ✓ | ✓ | ✓ |
