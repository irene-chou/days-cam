# 開發約定：檔案所有權、驗收分級、等待中的提示、易誤判處

任務卡改用 GitHub issue；原本 `TASKS*.md` 中仍有效的共用規則整理於此。卡片歷史以 issue／PR 與 git 歷史為準。

## 驗收分級

| 級別 | 含義 | 誰執行 |
|---|---|---|
| **A. 可自動跑** | 單元測試、靜態檢查、view model 測試、模擬器 UI 操作 | 開發者在本機跑相關測試 class 自驗（完整測試由 CI 分片執行，見 [WORKFLOW 開發](WORKFLOW.md#開發)），reviewer 核對；`risk:high` 卡另由獨立 QA 驗收 |
| **B′. 設計對照** | 截 SwiftUI `#Preview` 或模擬器畫面，與 `docs/design/` 設計稿並排比對版面、顏色、間距 | agent；結果截圖貼 PR 由人類確認 |
| **B. 需人類實機** | 相機、閃光燈、實際拍照與烘焙結果目視、相簿權限彈窗 | 人類 |

**共用測試情境**（卡片另寫除外）：`DAYSCAM_FAKE_TODAY=2026-01-10`（`#if DEBUG` 時間覆寫），設定檔「小寶」起始日 2026-01-01、`dayOne`、只顯示天數 → 疊字 `第 10 天`。

**2.0 UI 測試 launch argument**（由對應卡實作，合併後補實際行為）：`-UITestRecordPhotos <n>`（假圖庫帶 n 張照片，`creationDate` 從 `DAYSCAM_FAKE_TODAY` 往回每天一張，#616）、`-UITestOpenFirstRecord`（啟動直接進第一本相簿的照片牆，#618）、`-UITestOpenExport`（啟動直接進匯出頁，#620）。 `-UITestSeedStartDate <yyyy-MM-dd>`（和 `-UITestFreshProfiles` 一起帶：該目錄第一次啟動時把預建相簿的起始日改成這一天，取代先用 `DAYSCAM_FAKE_TODAY=<起始日>` 多啟動一次的舊寫法；同一個目錄重新啟動不再改，測試中途改過的起始日不會被蓋回去；沒給值或格式不對就不動作。新的 UI 測試要「起始日 ≠ 今天」一律用它，不要再寫 `seeding` 那段，#825）。 `-UITestAddPhotosPick <n>`（假圖庫多放 n 張不在相簿裡的照片，「加入照片」不開系統選照片畫面、直接選這 n 張）與 `-UITestAddPhotosDelay <秒>`（加入時等這麼久，用來看處理中膠囊，#805）。 `-UITestImageDelay <秒>`（畫面用的讀圖等這麼久才回最終圖或失敗）、`-UITestImageLowResFirst`（先立刻回一張低解析度圖）、`-UITestImageFailure`（讀圖失敗）：只作用在 `displayImageUpdates`（檢視頁、匯出面板預覽、文字樣式頁預覽），`thumbnail`、`displayImage`、`fullImage` 不受影響（#810）。

**設計稿是視覺依據，PRD 是規格依據**，兩者衝突時照 PRD。驗收指令寫法見 [WORKFLOW 驗收指令規則](WORKFLOW.md#驗收指令規則)。

## 檔案所有權

**一個檔案只有一個擁有者。需要改別人的檔案時，回報 Lead，不要自己動手。**

| 擁有者 | 檔案 |
|---|---|
| core-style | `Models/`（`CaptureSettings.swift` 除外，含 `OverlayStyle.swift`、`ExportFormat.swift`、`FontCatalog*.swift`）、`Services/OverlayMetrics.swift`、`OverlayRenderer.swift`、`TemplateRenderer.swift`、`DayCountCalculator.swift`、`ComparisonRenderer.swift`（`ComparisonPicker`、`ComparisonRenderer`，#723）、`RecentColorsStore.swift` |
| core-device | `Models/CaptureSettings.swift`、`Services/CameraService.swift`、`CaptureSettingsStore.swift`、`ImageCropper.swift`、`ProfileStore.swift`、`PhotoSaver.swift`、`RecordAlbumLibrary.swift`、`LegacyDataMigrator.swift`、`CapturedPhotoStore.swift`、`AlbumSettingsStore.swift`、`FontLibrary.swift`、`FontDownloader.swift` |
| ui-shell | `Views/` 下除了 ui-panel 那幾項以外的全部（含 `CameraScreen.swift`、`CameraScreenModel.swift`、`OverlayTextView.swift`、`ProfileListModel*.swift`、`Views/Theme/`、`Views/CameraToolbar/`、`Views/ProfileManager/`、`Views/Gallery/`、`Views/Records/`，含 `ComparisonModel.swift`、`ComparisonSheet.swift`，#725）、`DaysCamApp.swift`、`Assets.xcassets`（`FontPreviews/` 除外） |
| ui-panel | `Views/OverlayPanel/` 下各分頁的 View 與 view model（含 `RulesTab*`［相簿編輯頁的單位列，#721］、`StyleTab*`、`FontLibrary*`、`FontLicenseView`；面板殼層 `OverlayPanelModel` 與容器 View 屬 ui-shell）、`Views/DisplaySettingsModel.swift`、`Views/ProfileEditModel.swift` |
| qa | `DaysCamTests/Acceptance/`。**不得修改任何產品程式碼**，發現 bug 回報不自己修 |
| Lead | `project.yml`、`.gitignore`、`README.md`、`docs/**`、`AGENTS.md`、`CLAUDE.md`、`.claude/`、`.codex/`、`.github/`、`scripts/`、`Assets.xcassets/FontPreviews/`、`Resources/FontLicenses/`、外部 repo `irene-chou/dayscam-fonts` |

- **單元測試**：`DaysCamTests/Unit/<來源檔名>Tests.swift` 歸該來源檔的擁有者，隨實作一起寫。
- **`project.yml` 只有 Lead 能改。** `sources` 是資料夾 glob，新增 `.swift` 檔不需要動它。

## 等待中的提示（UI）

使用者做了動作、App 要等非同步工作（原生相簿讀寫、匯出、權限、下載）才有結果時（#805，2027-01-01 人類要求）：

1. **按下後 0.1 秒內畫面要有提示**，工作結束（成功或失敗）提示才消失。忙碌狀態放在 view model 的 `@Published`，在第一個 `await` 之前設定、用 `defer` 清掉，失敗與逾時才不會留著。
2. **觸發的按鈕還在畫面上**：按鈕換成 `ProgressView` 並停用。現成寫法：照片牆「加進相簿」（`isSyncingAlbum`）、`ExportPrimaryButton(isBusy:)`、`SelectionActionButton(isBusy:)`、`BarIconButton(isBusy:)`、「建立新相簿」列（`AlbumPickerModel.isCreatingAlbum`）、權限說明頁「繼續」（`PhotoWallModel.isRequestingAccess`）。動作中間夾著對話框（移除／刪除）時，轉圈放在開對話框的那顆按鈕上。
3. **觸發的畫面已經關掉**（例如系統選照片的畫面）：在原本 toast 的位置顯示處理中膠囊 `BusyToastView`（`ToastView.swift`，和 `ToastView` 同外觀、文字左邊多一個轉圈），不自動消失，由狀態控制；出現時對 VoiceOver 朗讀文字一次。現成寫法：加入照片（`PhotoWallModel.addingPhotoCount`，identifier `busyToast`）。
4. **等待中要擋住會重複觸發同一件事的按鈕**（view 停用，view model 也要擋第二次呼叫）；失敗時提示消失並照原本的方式報錯。
5. **測試**：view model 用會暫停的假圖庫（`AlbumCreationLatch`、`FakeRecordAlbumLibrary.onAddAssets`／`onCreateAlbum`、`GatedAlbumLibrary`）驗證「進行中有狀態、成功／失敗／逾時後清掉」；UI 測試用 launch argument 讓工作慢下來，不在產品路徑加 `sleep`。
6. 同步在主執行緒做完的工作（寫設定檔、讀相簿清單）畫面來不及更新，加提示沒有用；慢到有感時要另開卡把工作移出主執行緒。
7. **圖片載入**（#810，檢視頁、匯出面板預覽、文字樣式頁預覽）：畫面用的圖走 `RecordAlbumLibrary.displayImageUpdates`，圖庫手邊有低解析度圖就先回一張（`isFinal == false`），最終圖到了再回一張；讀不到以 throw 結束。畫面狀態統一用 `DisplayImageLoader`＋`ImageLoadStatusView`：
   - 開始讀圖後 **0.3 秒**還沒有任何圖才在圖的位置中央顯示 `ProgressView`（本機照片不閃一下）；有圖（含低解析度圖）就不顯示。最終圖到了直接換上，不做過場。
   - 讀圖失敗（含離線下載不到 iCloud 原圖）顯示圖示加「無法載入照片」，不留空白，也不留著低解析度圖冒充成品；沒有重試鍵，換頁或重開會重讀。
   - 同一張照片已經有清楚的圖時重讀（改樣式、放大後要更大的圖），不會被低解析度圖或失敗蓋掉；換另一張照片時舊圖最多留 0.3 秒，之後換成轉圈。
   - 顏色用該畫面現有的 token，不新增顏色；identifier 為 `<前綴>Loading`／`<前綴>LoadFailed`（`photoDetail`、`batchExportPreview`、`exportPreview`）。檢視頁顯示低解析度圖時，`photoDetailImage` 的 accessibility value 是「低解析度預覽」。
   - 等圖期間不擋「匯出」：匯出與烘焙只讀 `fullImage`，**低解析度圖與畫面用的圖都不可以當成匯出、烘焙或存檔的來源**。
   - 照片牆格子與對比卡縮圖（`thumbnail`）維持灰底佔位，不加轉圈。
   - 測試：`FakeRecordAlbumLibrary` 的 `displayImageDelay`／`servesLowResolutionFirst`／`displayImageFailure`／`onDisplayImage`；0.3 秒的判斷用 `DisplayImageLoader(sleep:)` 注入。

## 易誤判處（不要報成回歸）

1. **自訂與系統字型是規格**：`UIFont(name:)` 用於系統內建字型與下載的開源字型（PRD-0.3 §4.1），不是違規。中文用所選字型畫出不是 bug，但仍不得為缺字另外指定 fallback 字型清單。
2. **`OverlayTheme` 沒有固定 5 組主題**：它是由 `OverlayStyle` 產生的渲染值，允許無裝飾（PRD-0.2 FR-10.10）。
3. **天數單位是任意勾選**：0.1 的「單位軌道」（`DisplayUnitTrack`、最小單位隨最大單位夾取）已刪除；舊 `(largest, smallest)` 對應到單位集合後，輸出文字必須與 0.1 相同（PRD-0.2 §4.3、§4.5）。
4. **舊畫面已刪**：0.1 的顯示設定面板、清單與編輯頁、切換選單不存在；其邏輯（FR-2.4 開關互鎖已於 #713 作廢、名稱 1～20 字等）由新 view model 測試涵蓋。
5. **「照片」權限（2.0，PRD-2.0 §7）**：第一次進相簿（照片牆）才請求 `.readWrite`，相機存進該相簿綁的原生相簿用的就是這個權限，不是違規；匯出只新增照片、不另請求；限制取用時不讀寫原生相簿，照片 ID 寫進 `fallbackAssetIDs`；啟動時不得詢問「照片」權限。0.2 FR-5.3′「存檔只請求 addOnly」與 #281 原生相簿開關已由 PRD-2.0 §7.6 取代。
6. **未知 `fontID` 改用蘋方**：舊設定檔升級後字型變蘋方是 PRD-0.3 §4.3 的預期結果，不是遷移遺失。
7. **字型解析回傳蘋方不一定是 bug**：字型不是 `available` 時，觀景窗、檢視頁與匯出都用蘋方（FR-5.14），要檢查的是各處一致。FR-16.14 的一次性提示 2.0 已淘汰（PRD-2.0 §9），沒有提示不是 bug。
8. **系統字型第一次比對會真的連網下載**（數 MB 到 66 MB）。單元測試一律注入假比對介面；只有標明的整合測試會連網，沒網路時略過並在 PR 註明。
9. **日期的渲染路徑永不讀取 `startDate`**（PRD FR-2.17）；**`startDate` 不可夾帶 `timeZone`**（PRD §4.1 不變條件 2）。
10. **`CameraScreen.swift` 由 ui-shell 獨佔**（2.0 起相機不是首頁，從照片牆進入；10～12 只描述相機與匯出面板本身）；ui-panel 要在觀景窗上加東西時向 ui-shell 提需求。
11. **面板第二層（疊字詳情）只有「樣式｜內容」兩段，面板打開就能拖曳疊字**（2026-11-09 #718 起第一層是圖層清單：疊字、底片日期，新建相簿兩層預設都關，沒有字不是回歸；戳記卡移到底片日期詳情）：「位置」分頁與 `PositionTabView` 已於 #568 移除，九宮格收進「內容」分頁「文字內容」卡的「位置」列（#567，`PositionGridView`，固定 88pt）。樣式分頁也能拖，是人類 2026-10-14 的決定；虛線框自 1.3.0（#599）起只在按住與面板打開瞬間出現，面板開著卻沒框不是漏畫，不是 bug（PRD-0.2 FR-8.4、FR-12.1、FR-12.4）；PRD-0.3 FR-17.3／17.5 的三段與位置分頁描述已過時。#568 一度把分頁名稱改成「版面」，1.3.0 #584 改回「內容」。
12. **橫拿時取景框疊字與圖示會轉、預覽層與介面不轉**（#571／#572，PRD 0.1 §6.6）：`CameraScreen` 把天數 HUD（2.0 起取景窗不再有疊字與底片日期，見 17）、倒數包成一層依 `ViewfinderRotation` 旋轉，`rotatedChrome` 只轉按鈕 label。橫拿時 `ImageCropper` 把 9:16 裁成 16:9、`.custom` 位置分數相對橫向成品，都是刻意的。模擬器角度永遠 90，UI 測試用 `-UITestCaptureRotationAngle`（餵的是取景框角度）。前鏡頭的 `captureRotationAngle` 與 `viewfinderRotationAngle` 不相等、後鏡頭相等，是刻意的（#600）；成品永遠用 capture 角度。
13. **2.0 相機存未印字的原圖，不經 bake**：快門後只依按下時的比例中心裁切（3:4 不裁，#712），不調色、不烘焙，直接存進相簿綁的原生相簿（PRD-2.0 FR-20.4、§6.3）。照片沒有疊字是刻意的；烘焙只在匯出頁，存成新照片、原圖不動。取景窗也不畫疊字（見 17），拍下的照片與取景窗一致。
14. **1.x 烘焙過的照片在 2.0 會出現兩層字**：舊照片像素裡已有疊字，照片牆／大圖再即時標一次，是 PRD-2.0 M-5 接受的結果，不是 bug。
15. **照片早於起始日印「前 N 天」**：「照片」時刻、拍攝日早於起始日時天數一律「前 N 天」，不套 `countingRule`、單位、年齡措辭、`dayCountFormat`（PRD-2.0 §6.2）；「今天」時刻起始日在未來仍印「還有 N 天」，兩者並存不是矛盾。
16. **D8（2026-11-01）改掉的 2.0 畫面不是回歸**：檢視頁下方「疊字只是預覽，照片本身沒有改動」已刪（FR-18.4）；原「匯出」頁改名「文字樣式」，打勾＝完成回上一頁、不匯出（2026-12-31 #787 起沒有打勾，改左上「收起」，見 20），匯出改在檢視頁「匯出」與照片牆選取（FR-19、FR-22）；照片牆底部改成右「拍照」膠囊、左「加入照片」圖示鍵（FR-17.6）；完整存取時建相簿就建空的原生相簿（FR-21.6）。「文字樣式」鍵不用 `textformat` 系列圖示（繁中會畫成「格式」字樣）。
17. **相機取景窗沒有疊字預覽、疊字鍵、相機內樣式面板與首次提示，改天數 HUD**（2026-11-11 人類裁定 D-11，#724／PR #730，取代 D9／#712 的疊字預覽）：取景窗只在拿著畫面的左下印一顆 HUD，兩行「天數文字＋今天日期（`yyyy.MM.dd`）」，**不顯示相簿名稱**（頂端膠囊已有，2026-11-12 人類裁定）；HUD 是介面、不受相簿的 `showOverlay`／`showDayCount` 影響，**相簿關閉日期時仍顯示日期**（已記為假設）；底列右側留空（`cameraStyleButton`、`overlayTip`、`dayscam.tips.overlayTapSeen` 已刪）；`CameraScreenModel` 沒有 `panelModel`／`styleEditor`，快門、對焦、水平儀不再有「面板開著」的條件；樣式入口只剩匯出頁。「第 N 天」HUD 回來不是 D9 的回歸（D9 刪 HUD 的決定被 D-11 推翻）。快速焦段控制在拿著畫面的右下、隨旋轉換角，四個方向都與 HUD 對角（2026-11-12 人類裁定）；9:16 直拿時 HUD 抬到「返回圖庫」縮圖上方、焦段控制抬到底列上緣上方 12pt（#731），不是漏貼邊。SE 9:16 全幅橫拿／倒拿時頂列蓋住 HUD 是已知問題 #733，不要當成新回歸。左上 `xmark` 已刪，離開相機用左下「返回圖庫」或下滑；頂端相簿膠囊是 1.x 設定檔膠囊外觀的回歸，點了是下拉選單（FR-20.8）。
18. **2026-11-07 合併的改版不是回歸**：檢視頁右上沒有 ⋯，底部「匯出｜刪除」（11/20 起加回左邊「文字樣式」鍵，見 19），單張匯出先開與批次共用的匯出面板，首次匯出對照表單已退役，面板有「隱藏文字」（2026-12-01 起同時藏疊字與底片日期，兩層都關的相簿才顯示為已隱藏且不能點；FR-18.5、FR-22.2～22.5，#679）；文字樣式「樣式」分頁是十款樣式膠囊＋9 主色＋底框鈕＋單行字級，沒有子分頁與「更多字型」清單，底框形狀由樣式決定、海報只有兩態（FR-19.3，#676／#678／#692／#693）；字型授權在 iOS「設定」→ DaysCam →「致謝」，App 內沒有入口（#677）；完整取用後 `fallbackAssetIDs` 補進原生相簿後變短是刻意的（FR-17.16，#680）；相機畫面音量鍵＝快門（放開才拍）、不調音量（FR-20.12，#686）；水平儀預設關、收合列是四顆（FR-20.13，#687）。**11/07 晚**：照片頁沒有首次指示泡泡（FR-18.8，#699；大圖「沒有疊字」已於 11/20 作廢，見 19）；相機頂列圓鍵沒有圓盤底色、疊字預覽開＝實心 `active` 圖示（FR-20.9，#700）；水平儀線是 1pt 細長線（FR-20.13，#701）。 **11/12（D-11）**：天數單位列與「「年」改成「歲」」搬到相簿編輯頁「起算」下面，內容分頁沒有「天數單位」小標與勾選框（「寫法」11/20 也搬走，見 19；#721，PRD-0.2 FR-11.3～11.5）；`DisplaySettingsModel` 少了 `toggleUnit`／`setUseAgeWording`／`Rejection` 是搬到 `RulesTabModel`，不是遺失；照片牆角標與檢視頁標題印相簿的單位文字（「3 個月又 6 天」，放不下整節去掉、不縮字；同一相簿有的格子印「N 天」有的印「N 個月」是 U-5，刻意；FR-17.5、FR-18.1，#722）；照片牆頂端多一張對比圖卡、對比圖提前到第一期、卡在選取模式淡出但保留位置、牆在最底收合時最後一列暫時被擋、限制取用不自動收合、展開時同時有 `›` 與收合鍵（FR-23，#723／#725，人類合併時接受）。
19. **2026-11-20 合併的改版不是回歸**：
    - **介面叫「相簿」、程式仍叫 Record／profile**（#746／PR #749）：使用者看到的「紀錄」一律改為「相簿」、量詞「本」；型別（`CameraProfile`、`RecordPhoto`、`RecordAlbumLibrary`）、檔名、identifier、`profiles.json` 欄位、`Views/Records/` 目錄不改，不要報成「用語不一致」。「照片」App 那本寫「「照片」App 的相簿」（文件簡稱原生相簿）。新安裝預設名稱「我的相簿」，既有資料不改名；照片牆 ⋯ 是「日期設定」（`calendar`）與「刪除相簿」，編輯頁最下方列是「同步到「照片」App」，刪除確認框內文先有「只從 DaysCam 移除。」。
    - **大圖會顯示疊字與底片日期，屬刻意**（#745／PR #752，取代 #699 的「大圖只顯示原圖」與 #738／PR #742 的疊字開關）：一律依該相簿的文字樣式畫，兩層都關時才是原圖；底列是「文字樣式｜匯出｜刪除」三顆等寬，「文字樣式」（`text.below.photo`、`photoDetailStyleButton`）開的是和匯出面板「調整文字樣式」同一個文字樣式頁，設定與匯出、對比圖共用。`showsOverlay`、`toggleOverlay`、`photoDetailOverlayToggle`、`photoDetailShowsOverlay` 已刪，不要當成遺漏。
    - **天數「寫法」在相簿編輯頁**（#747／PR #750）：列序為名稱、日期、起算、單位、寫法、「年」改成「歲」；寫法永遠顯示，文字內容卡沒有寫法列不是遺失（PRD-0.2 FR-11 位置已被取代）。
    - **最大字級時編輯頁單位列可變 2×2、起算可上下排、日期選擇器字級封頂 `accessibility3`**（#751／PR #753）：是為了不讓頁面比視窗寬，不是版面壞掉；預設字級仍一行四格。
    - **對比圖沿用匯出面板、依比例排版**（#740／PR #744）：同比例不裁、不同比例裁切並對準主體、兩張都橫拍上下排、輸出比例不固定；舊的「裁正方形、2160×1080」與 #723 驗收 4 已作廢；表單有「隱藏文字」「調整文字樣式」。對比圖每格印的是疊字文字（日期、名稱、天數依勾選），和大圖、匯出一致；照片牆對比卡的縮圖角標只印天數，屬介面文字（2026-11-27）。
    - 照片牆設定變更不再重抓原生相簿（#739／PR #743）：只重算顯示，相簿或 `fallbackAssetIDs` 變了才重抓，不是漏更新。
20. **2026-12-30／31 合併的改版不是回歸**：
    - **新安裝沒有預設相簿**（#763／PR #765）：第一次啟動相簿列表是空的，顯示「還沒有相簿」、一行說明與置中主按鈕「建立第一本相簿」（`createFirstRecordButton`；2026-12-31 起取代提示泡泡 `firstRecordTip` 與「＋」光暈，#786／PR #794，沒有泡泡與光暈不算回歸；PRD-2.0 FR-16.7）；損毀復原、記錄全壞、1.x 遷移仍建「我的相簿」。UI 測試帶 `-UITestSkipOnboarding` 時照舊預建「我的相簿」；測首次啟動的測試不帶它。
    - **「新增相簿」不自動叫出鍵盤**（#763，FR-21.8）：要先點名稱欄才能打字。
    - **「照片」App 相簿頁先出 skeleton**（#764／PR #766）：相簿清單背景讀取，讀完前只有「建立新相簿」列加 4 列骨架。
    - **文字樣式頁只有左上「收起」一顆關閉鍵**（#787／PR #799）：左上是 `chevron.down`「收起」（`exportCloseButton`），面板標題列右邊沒有打勾，圖層詳情頁也一樣；`xmark`「取消」（`exportCancelButton`）與 `checkmark`「完成」（`stylePanelDoneButton`）已移除，不是漏畫。改動一改就存，「收起」不還原；圖示向下不向左是人類確認過的（PRD-2.0 FR-19.1）。
    - **相簿列表沒有排序鈕，長按拖曳排序**（#767 → PR #770，取代 #768 的排序選單）：順序就是 `profiles` 陣列順序，沒有把手；相機切換選單同順序，非「最近更新」順序不是 bug。
21. **檢視頁「匯出」、照片牆「拍照」是大膠囊，檢視頁底列和照片牆選取列長得不一樣**（2026-12-31 人類裁定，#774）：兩顆主按鈕高 52pt、撐滿整列（`PrimaryActionBar.swift`）；檢視頁「文字樣式」移到導覽列右上角（只有圖示，18 說的「右上沒有 ⋯」仍成立），底部「刪除」是右側沒有文字的 44pt 圖示鍵。照片牆選取列仍是 `SelectionActionBar` 的等寬圖示鍵，兩者不再同高同位置，不是漏改；identifier 全部沿用。
22. **等待中的提示是刻意的**（#805）：加入照片等待中，照片牆在 toast 的位置出現處理中膠囊「正在加入 N 張照片…」（`busyToast`），「加入照片」（`addPhotosButton`）停用，成功後不另外跳「已加入」；選取列與檢視頁的「刪除」在移除／刪除進行中（含系統確認框還開著時）換成轉圈並停用，「匯出」一併停用；「照片」App 相簿頁的「建立新相簿」列建立中換成轉圈並停用。權限說明頁「繼續」從按下到補建相簿結束都是轉圈並停用。這些停用與轉圈不是回歸，規則見[等待中的提示](#等待中的提示ui)。 **圖片載入**（#810）：檢視頁、匯出面板預覽、文字樣式頁預覽的圖可能先模糊再變清楚（含放大後重讀），等超過 0.3 秒出現轉圈，讀不到顯示「無法載入照片」；這些都是刻意的。`displayImage`（對比圖預覽）與 `thumbnail` 仍只回一張最終圖。
