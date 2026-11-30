# ポケットVR

iPhoneをスマホ用VRゴーグルに入れて遊ぶ、オールインワンVRアプリです。

- **6DoF**：ARKitで頭の位置と向きを追跡。実際に歩くと、VRの中でも動けます
- **ハンドトラッキング**：背面カメラの映像から、Visionで両手の指（21点）を認識します
  - 指でボタンや玉に**さわる**
  - 親指と人差し指で**つまむ**と、見ているものを選択
  - **見つめる**だけでも選択できます（手の追跡OFFのとき）
- 左右2画面のステレオ表示。レンズの間隔と視野の広さは調整できます
- 夜・夕焼け・昼の3つの景色、浮島の世界、ホタル、雲の海
- ミニゲーム「玉わり」（45秒、金色の玉は3点）
- プレイエリアの端（半径1.5m）に近づくと、壁と警告音で知らせます

## 必要なもの

- ARKitに対応したiPhone（iOS 16以上）
  - LiDAR付きのProモデルだと、手の奥行きをより正確に測れます
- **前にカメラ用の穴がある**スマホVRゴーグル
- iPhoneにアプリを入れるためのWindows PC（無料）、またはApple Developer Program（有料）

## iPhoneに入れる方法（Windows PC・無料）

1. このリポジトリの **Releases** から `PocketVR.ipa` をダウンロードします
2. PCに **iTunes** と **iCloud** を、Appleの公式サイトから入れます（Microsoft Store版は使えません）
3. **Sideloadly**（sideloadly.io）を入れて起動します
4. iPhoneをUSBケーブルでPCにつなぎます
5. SideloadlyにApple IDを入力し、`PocketVR.ipa` をドラッグして「Start」を押します
6. iPhoneで **設定 → 一般 → VPNとデバイス管理** を開き、自分のApple IDを「信頼」します
7. **設定 → プライバシーとセキュリティ → デベロッパモード** をオンにします（再起動されます）

無料のApple IDで入れたアプリは、**7日で使えなくなります**。そのときは同じ手順でもう一度入れてください（データは消えません）。

## 遊び方

1. 明るくて、まわりに物がない場所に立ちます
2. アプリを開いて「VRで始める」を押し、カメラを許可します
3. iPhoneを横向き（ホームバーが右）にして、ゴーグルにセットします
4. 目の前のメニューに指でさわるか、見つめて選びます
5. 画面を長押しすると、いま見ている方向が正面になります

## 開発メモ

- Macがなくても、GitHub Actions（macOSのクラウド環境）でビルドできます。`main` にpushすると自動でビルドされ、Releasesに `PocketVR.ipa` が置かれます
- Xcodeのプロジェクトは [XcodeGen](https://github.com/yonaskolb/XcodeGen) で `project.yml` から作ります
- ビルドのログは `ci-logs` ブランチに保存されます

| ファイル | 中身 |
| --- | --- |
| `VRViewController.swift` | ARKitセッション、左右の目の描画、視線・タッチ・つまみの入力 |
| `Hands.swift` | Visionで手を検出して3Dにする処理と、手の表示 |
| `World.swift` | 浮島の世界、空、景色の切り替え、プレイエリアの壁 |
| `Game.swift` | ミニゲーム「玉わり」 |
| `StartViewController.swift` | スタート画面と設定 |
| `Sound.swift` | 効果音（コードで音を合成） |
