# LiveWall（AltStore用ソース一式）

自分で選んだ動画を、iPhoneの縦長サイズ（9:19.5）に中央クロップして Live Photo に変換し、写真アプリに保存するアプリ「LiveWall」のソース一式です。
保存した Live Photo は「設定 ＞ 壁紙」からロック画面の動く壁紙に設定できます。

パソコンは使いません。以下の手順はすべて iPhone だけでできます。

## 中身

| ファイル | 説明 |
|---|---|
| `LiveWall/Sources/LiveWallApp.swift` | アプリの入口 |
| `LiveWall/Sources/ContentView.swift` | 画面（動画を選ぶ・長さ 3/5/8 秒・変換ボタン） |
| `LiveWall/Sources/LivePhotoConverter.swift` | クロップ、トリミング、Live Photo 化、写真アプリへの保存 |
| `project.yml` | XcodeGen 用のプロジェクト設定（.xcodeproj はビルド時に自動生成） |
| `.github/workflows/build.yml` | GitHub Actions：Mac でビルドして IPA と AltStore ソース（apps.json）を作る |
| `apps.json.template` | 生成される AltStore ソースのサンプル（中身の確認用。そのまま使うものではありません） |

## 手順

### 1. GitHub アカウントを作る

1. Safari（または GitHub アプリ）で github.com を開き、「Sign up」からアカウントを作成します。
2. メールアドレス、パスワード、ユーザー名を決めるだけです（無料）。

### 2. 新しいリポジトリを作る

1. GitHub にログインした状態で、右上の「＋」→「New repository」を開きます。
2. Repository name は何でもOKです（例：`livewall`）。
3. 「Public」を選んで「Create repository」を押します。
   - Public にする理由：AltStore が apps.json と IPA をログインなしで取得するためです。ソースコードが公開されますが、個人情報は入っていません。

### 3. この一式のファイルをアップロードする

GitHub のWebサイト（スマホ表示）からアップロードできます。

1. 作ったリポジトリのページで「uploading an existing file」を押します（見当たらない場合は「Add file」→「Upload files」）。
2. このzipを解凍して出てきたファイルを、フォルダ構成のままアップロードします。
   - スマホの「ファイル」アプリから複数選択できます。
   - **大事な注意**：`.github/workflows/build.yml` は隠しフォルダの中にあります。GitHub のWebアップロードでは隠しフォルダをそのまま上げにくいので、その場合は次の方法を使ってください。
     1. リポジトリのページで「Add file」→「Create new file」
     2. ファイル名の欄に `.github/workflows/build.yml` と入力（スラッシュを入れるとフォルダが自動で作られます）
     3. この一式の `build.yml` の中身をコピーして貼り付け、「Commit changes」
   - 同じやり方で、他のファイルも1つずつ作れます。ファイル名は次の4つ＋1つです。
     - `project.yml`
     - `LiveWall/Sources/LiveWallApp.swift`
     - `LiveWall/Sources/ContentView.swift`
     - `LiveWall/Sources/LivePhotoConverter.swift`
     - `.github/workflows/build.yml`
3. すべてのファイルがリポジトリに表示されればアップロード完了です。

### 4. Actions を有効にしてビルドを待つ

1. リポジトリの「Actions」タブを開きます。初めての場合「I understand my workflows, enable them」のようなボタンが出たら押して有効化します。
2. ファイルをアップロード（push）した時点で自動でビルドが始まります。始まらない場合は、Actions タブで「Build LiveWall IPA & AltStore Source」→「Run workflow」を押します。
3. ビルドには少し時間がかかります（目安は数分〜十数分）。緑のチェックが付けば成功です。

### 5. 成功したか確認する（2か所）

1. **Release**：リポジトリの「Releases」に「LiveWall 1.0」があり、`LiveWall.ipa` が添付されていること。
2. **Pages（ソースURL）**：ブラウザで次のURLを開いて、JSON（文字の羅列）が表示されること。
   - `https://＜あなたのユーザー名＞.github.io/＜リポジトリ名＞/apps.json`
   - 例：ユーザー名が `chiaki`、リポジトリ名が `livewall` なら `https://chiaki.github.io/livewall/apps.json`
   - 404 になる場合は、リポジトリの「Settings ＞ Pages」で Source が「GitHub Actions」になっているか確認してください（ワークフローが自動で有効化しますが、反映に少し時間がかかることがあります）。

### 6. AltStore にソースを追加してインストール

1. AltStore を開き、「Sources」（ソース）の画面で「＋」を押します。
2. 上の apps.json のURLを貼り付けて追加します。
3. ソース内に「LiveWall」が表示されるので、「GET」／「インストール」を押します。
4. ホーム画面に LiveWall のアイコンが出ればインストール完了です。

## アプリの使い方

1. LiveWall を開く。
2. 「動画を選ぶ」から、壁紙にしたい動画を選ぶ（写真アプリへのアクセス許可が出たら許可）。
3. 長さを 3秒 / 5秒 / 8秒 から選ぶ（動画がそれより短ければ、動画の長さまでになります）。
4. 「Live Photoに変換して保存」を押す。
   - 動画は中央で縦長（9:19.5）に切り抜かれます。音声は入りません。
5. 「できました！」と出たら写真アプリに Live Photo が保存されています。

## Live Photo を壁紙に設定する

1. 「設定 ＞ 壁紙 ＞ 新規追加（＋）」を開く。
2. 「写真」から、変換した Live Photo を選ぶ（写真アプリで長押しして動けば Live Photo です）。
3. 必要なら位置を調整して「追加」→「壁紙として設定」。
4. ロック画面で画面を長押しすると動画が再生されます。

## 注意事項

- **署名とリフレッシュ**：インストールしたアプリがいつまで使えるか、更新（リフレッシュ）が要るかどうかは、お使いの AltStore の種類（Classic / PAL など）と署名の仕組みによります。単体でソース追加・インストールできる環境であれば、そのまま使い続けられます。期限切れの表示が出たら、AltStore で再インストール／リフレッシュしてください。
- **最初のビルドは失敗することがあります**：このソースは Mac のない環境で作成したため、最初の GitHub Actions ビルドが実質的に最初のコンパイル確認です。失敗した場合は次を見てください。
  - リポジトリの「Actions」タブ → 失敗した実行（赤い×）→ 赤くなっているステップを開くと、エラー内容（ログ）が読めます。
  - エラーの文面をそのままコピーして相談してもらえれば、直し方を一緒に見られます。
- **対応環境**：iOS 17 以上。
- **プライバシー**：変換はすべて iPhone の中で完結します。動画が外部に送信されることはありません。
