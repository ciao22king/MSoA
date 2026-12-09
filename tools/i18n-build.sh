#!/bin/bash
# One-off generator for data/i18n/*.tsv — kept in the tree so the catalogues can
# be regenerated after a message changes. Run from the repository root:
#
#   tools/i18n-build.sh
#
# Apache 2.0. The output is plain TSV: English line, TAB, translation.
set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
out="$root/data/i18n"
mkdir -p "$out" || exit 1
tab=$(printf '\t')

# line <file> <english> <italian> <japanese>
line() {
  printf '%s%s%s\n' "$2" "$tab" "$3" >>"$1.it"
  printf '%s%s%s\n' "$2" "$tab" "$4" >>"$1.ja"
}

reset() {
  : >"$1.it"
  : >"$1.ja"
  {
    printf '# MSoA — Italian catalogue.\n'
    printf '# English line<TAB>translation. A line this file does not hold stays\n'
    printf '# English: that is the contract, not a gap. Regenerate with tools/i18n-build.sh.\n'
  } >>"$1.it"
  {
    printf '# MSoA — Japanese catalogue.\n'
    printf '# English line<TAB>translation. A line this file does not hold stays\n'
    printf '# English: that is the contract, not a gap. Regenerate with tools/i18n-build.sh.\n'
  } >>"$1.ja"
}

base="$out/_tmp"
reset "$base"

# --- headings ---------------------------------------------------------------
line "$base" "Result" "Risultato" "結果"
line "$base" "Summary" "Riepilogo" "概要"
line "$base" "Updated" "Aggiornato" "更新完了"
line "$base" "MSoA scan" "MSoA analisi" "MSoA スキャン"
line "$base" "MSoA inspect" "MSoA ispezione" "MSoA 検査"
line "$base" "MSoA compat" "MSoA compatibilità" "MSoA 互換性"
line "$base" "MSoA convert" "MSoA conversione" "MSoA 変換"
line "$base" "MSoA shim" "MSoA shim" "MSoA シム"
line "$base" "MSoA doctor" "MSoA controllo" "MSoA 診断"
line "$base" "MSoA detect" "MSoA rilevamento" "MSoA 検出"
line "$base" "MSoA history" "MSoA cronologia" "MSoA 履歴"
line "$base" "MSoA plugins" "MSoA plugin" "MSoA プラグイン"

# --- what a scan/compat says about an app -----------------------------------
line "$base" "  Nothing to do: the app can open as it is." \
  "  Niente da fare: l'app si apre così com'è." \
  "  何もする必要はありません: このアプリはそのまま起動できます。"
line "$base" "  Only the version gate stands in the way." \
  "  C'è solo il controllo di versione da superare." \
  "  妨げになっているのはバージョンのゲートだけです。"
line "$base" "  No translation needed: open it normally." \
  "  Non serve tradurre: aprila normalmente." \
  "  変換は不要です: そのまま開いてください。"
line "$base" "  Third-party libraries are missing from the bundle." \
  "  Mancano librerie di terze parti nel bundle." \
  "  バンドルにサードパーティのライブラリがありません。"
line "$base" "  Third-party libraries are missing from the bundle. Put compatible" \
  "  Mancano librerie di terze parti nel bundle. Metti delle versioni compatibili" \
  "  バンドルにサードパーティのライブラリがありません。互換性のあるものを"
line "$base" "  builds in ~/.msoa/frameworks (or pass --frameworks DIR) first." \
  "  in ~/.msoa/frameworks (o passa --frameworks DIR) prima di tutto." \
  "  先に ~/.msoa/frameworks (または --frameworks DIR) に入れてください。"
line "$base" "  Put them in ~/.msoa/frameworks (or pass --frameworks DIR), then run msoa translate." \
  "  Mettile in ~/.msoa/frameworks (o passa --frameworks DIR), poi esegui msoa translate." \
  "  ~/.msoa/frameworks (または --frameworks DIR) に入れてから msoa translate を実行してください。"
line "$base" "  Translation also needs a framework pack for the libraries listed above." \
  "  La traduzione richiede anche un pacchetto di framework per le librerie qui sopra." \
  "  変換には、上に挙げたライブラリ用のフレームワークパックも必要です。"
line "$base" "  The gate is patchable, but system libraries this macOS never had" \
  "  Il controllo è modificabile, ma mancano librerie di sistema che questo macOS" \
  "  ゲートは書き換えられますが、この macOS には存在しないシステムライブラリが"
line "$base" "  are missing. The shim makes the app start anyway." \
  "  non ha mai avuto. Lo shim fa comunque partire l'app." \
  "  不足しています。シムを使えばアプリは起動します。"
line "$base" "  compatibility notes:" "  note di compatibilità:" "  互換性の注意:"
line "$base" "  missing dependencies:" "  dipendenze mancanti:" "  不足している依存関係:"
line "$base" "  Native dependencies outside the system:" \
  "  Dipendenze native fuori dal sistema:" \
  "  システム外のネイティブ依存関係:"
line "$base" "  Mach-O payloads:" "  Payload Mach-O:" "  Mach-O ペイロード:"
line "$base" "  Compatibility shim:" "  Shim di compatibilità:" "  互換シム:"
line "$base" "  the rest of that framework still returns NULL." \
  "  il resto di quel framework restituisce comunque NULL." \
  "  そのフレームワークの残りは依然として NULL を返します。"

# --- the end of a translation ------------------------------------------------
line "$base" "  The original is still there: add --replace to keep only the translated copy." \
  "  L'originale è ancora lì: aggiungi --replace per tenere solo la copia tradotta." \
  "  元のファイルは残っています: 変換したコピーだけを残すには --replace を付けてください。"
line "$base" "  One command does the whole job:  msoa install <input>" \
  "  Un solo comando fa tutto:  msoa install <input>" \
  "  1 つのコマンドで完了します:  msoa install <input>"
line "$base" "  (lowers the gates, optimises for this Mac, installs, drops the installer)" \
  "  (abbassa i controlli, ottimizza per questo Mac, installa, elimina l'installer)" \
  "  (ゲートを下げ、この Mac に最適化し、インストールし、インストーラを削除します)"
line "$base" "  If it crashes anyway, this Mac is missing an API the app uses." \
  "  Se va comunque in crash, a questo Mac manca un'API che l'app usa." \
  "  それでもクラッシュする場合、この Mac にはアプリが使う API がありません。"
line "$base" "  That is a hard limit of translation, not a bug: run msoa inspect for details." \
  "  È un limite della traduzione, non un bug: esegui msoa inspect per i dettagli." \
  "  これは変換の限界であり、不具合ではありません: 詳細は msoa inspect で確認してください。"
line "$base" "  It may still fail to launch: unresolved libraries are listed above." \
  "  Potrebbe comunque non partire: le librerie irrisolte sono elencate sopra." \
  "  起動に失敗する可能性があります: 未解決のライブラリは上に表示されています。"
line "$base" "  Every call is printed on stderr and appended to that file." \
  "  Ogni chiamata viene stampata su stderr e aggiunta a quel file." \
  "  すべての呼び出しは stderr に表示され、そのファイルに追記されます。"

# --- notes -------------------------------------------------------------------
line "$base" "dry run: nothing was written" \
  "prova a vuoto: non è stato scritto nulla" \
  "ドライラン: 何も書き込まれていません"
line "$base" "dry run: nothing was built" \
  "prova a vuoto: non è stato compilato nulla" \
  "ドライラン: 何もビルドされていません"
line "$base" "dry run: nothing will be downloaded or replaced" \
  "prova a vuoto: nulla verrà scaricato o sostituito" \
  "ドライラン: ダウンロードも置き換えも行われません"
line "$base" "the original was kept; remove it yourself if you want only the translated copy" \
  "l'originale è stato tenuto; rimuovilo tu se vuoi solo la copia tradotta" \
  "元のファイルは保持されました。変換したコピーだけを残す場合は手動で削除してください"
line "$base" "no release tag installed (msoa --selfupdate installs the latest release)" \
  "nessun tag di release installato (msoa --selfupdate installa l'ultima release)" \
  "リリースタグがインストールされていません (msoa --selfupdate で最新リリースを導入できます)"
line "$base" "installer dropped: only the translated app is left" \
  "installer eliminato: resta solo l'app tradotta" \
  "インストーラは削除されました: 変換したアプリだけが残ります"
line "$base" "transport only: bytes are carried over, nothing is patched or signed" \
  "solo trasporto: i byte vengono spostati, nulla viene modificato o firmato" \
  "転送のみ: バイトを移すだけで、書き換えも署名も行いません"
line "$base" "the app may still launch; Gatekeeper will ask you to confirm once" \
  "l'app potrebbe partire lo stesso; Gatekeeper chiederà conferma una volta" \
  "アプリは起動できる可能性があります。Gatekeeper が一度だけ確認を求めます"
line "$base" "codesign is not available: skipping signature verification" \
  "codesign non è disponibile: salto la verifica della firma" \
  "codesign が利用できないため、署名の検証を省略します"
line "$base" "verification skipped (--no-sign)" \
  "verifica saltata (--no-sign)" \
  "検証を省略しました (--no-sign)"
line "$base" "the signature does not verify: the app would be killed at launch" \
  "la firma non verifica: l'app verrebbe uccisa all'avvio" \
  "署名が検証できません: 起動時にアプリは強制終了されます"
line "$base" "the -10810 error from Launch Services comes after that; it is not the cause" \
  "l'errore -10810 di Launch Services arriva dopo: non è la causa" \
  "-10810 エラーは Launch Services が後から返すもので、原因ではありません"
line "$base" "the translated copy is not installed: it would be killed at launch" \
  "la copia tradotta non viene installata: verrebbe uccisa all'avvio" \
  "変換したコピーはインストールされません: 起動時に強制終了されます"
line "$base" "codesign failed on the payloads listed above" \
  "codesign ha fallito sui payload elencati sopra" \
  "上に挙げたペイロードで codesign が失敗しました"
line "$base" "the original signature cannot be restored: reinstall the app from the vendor" \
  "la firma originale non si può ripristinare: reinstalla l'app dal fornitore" \
  "元の署名は戻せません: ベンダーから再インストールしてください"
line "$base" "the shimmed bundle does not verify: the app would be killed at launch" \
  "il bundle con lo shim non verifica: l'app verrebbe uccisa all'avvio" \
  "シムを適用したバンドルが検証できません: 起動時に強制終了されます"
line "$base" "putting the bundle back the way it was" \
  "sto rimettendo il bundle com'era" \
  "バンドルを元の状態に戻しています"
line "$base" "optimisation skipped (--no-optimize)" \
  "ottimizzazione saltata (--no-optimize)" \
  "最適化を省略しました (--no-optimize)"
line "$base" "no framework packs configured" \
  "nessun pacchetto di framework configurato" \
  "フレームワークパックが設定されていません"
line "$base" "offline mode: no request was made (MSOA_OFFLINE=1)" \
  "modalità offline: nessuna richiesta effettuata (MSOA_OFFLINE=1)" \
  "オフラインモード: リクエストは送信されていません (MSOA_OFFLINE=1)"
line "$base" "  no translated apps recorded yet." \
  "  nessuna app tradotta registrata." \
  "  変換したアプリはまだ記録されていません。"
line "$base" "  no translations recorded yet" \
  "  nessuna traduzione registrata" \
  "  変換の記録はまだありません"

# --- what MSoA reports as done ----------------------------------------------
line "$base" "MSoA is ready" "MSoA è pronto" "MSoA の準備ができました"
line "$base" "ad-hoc signature applied" \
  "firma ad-hoc applicata" \
  "ad-hoc 署名を適用しました"
line "$base" "quarantine flag cleared" \
  "attributo di quarantena rimosso" \
  "隔離属性を解除しました"
line "$base" "copied the bundle" \
  "bundle copiato" \
  "バンドルをコピーしました"
line "$base" "re-signed after removing the shim" \
  "firmato di nuovo dopo aver rimosso lo shim" \
  "シムを削除した後に再署名しました"
line "$base" "pkgutil (needed to expand .pkg installers)" \
  "pkgutil (serve per espandere gli installer .pkg)" \
  "pkgutil (.pkg インストーラの展開に必要)"
line "$base" "clang and nm (needed for msoa shim)" \
  "clang e nm (servono per msoa shim)" \
  "clang と nm (msoa shim に必要)"

mv "$base.it" "$out/it.tsv"
mv "$base.ja" "$out/ja.tsv"
printf 'wrote %s and %s\n' "$out/it.tsv" "$out/ja.tsv"
