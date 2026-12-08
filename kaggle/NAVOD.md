# Trénink vlastního bota zdarma na Kaggle

Kaggle zdarma půjčuje grafickou kartu přibližně na 30 hodin týdně. Jedno sezení smí běžet nejvýš
12 hodin. Náš notebook proto trénuje asi 11,5 hodiny, uloží rozpracovaný trénink a příští sezení na
něj naváže. Týdně tak zvládneš asi dvě sezení.

## Jednou na začátku

1. Založ si účet na [kaggle.com](https://www.kaggle.com).
2. V nastavení účtu (vpravo nahoře ikona → **Settings**) ověř **telefonní číslo**. Bez toho
   Kaggle nepovolí notebooku internet ani grafickou kartu.
3. Stáhni si soubor notebooku:
   [deepstruggle_kaggle.ipynb](https://github.com/FrogFromHeII/DeepStruggle/raw/kaggle-training/kaggle/deepstruggle_kaggle.ipynb).
4. Na Kaggle dej **Create → New Notebook**, pak v menu **File → Import Notebook** a nahraj stažený
   soubor.
5. V panelu vpravo (**Session options**) nastav:
   - **Accelerator: GPU T4 x2** (P100 je na tuhle verzi knihoven moc stará),
   - **Internet: On**.
6. Notebook si pojmenuj, třeba `deepstruggle-trenink`.

## Každé sezení

1. Vpravo nahoře klikni **Save Version**, zvol **Save & Run All (Commit)** a potvrď **Save**.
   Notebook poběží na pozadí, prohlížeč i počítač můžeš zavřít.
2. Asi za 12 hodin je hotovo. V přehledu verzí otevři tu poslední a v záložce **Output** najdeš:
   - `bot_latest.onnx`, tedy aktuálního bota, kterého si můžeš stáhnout a zahrát si s ním,
   - složku s rozpracovaným tréninkem (pro další sezení).
3. **Navázání:** před dalším sezením otevři notebook (**Edit**), vpravo dej **Add Input**, najdi
   svůj notebook `deepstruggle-trenink` a přidej ho. Notebook si pak sám najde poslední uložený
   trénink. Pokud už vstup přidaný máš, zkontroluj, že ukazuje na **nejnovější verzi**: když u něj
   Kaggle nabízí aktualizaci, potvrď ji. Pak znovu **Save Version → Save & Run All**.

Když vstup nepřidáš, začne trénink znovu od nuly.

## Jak si s botem zahrát

Otevři [mihaild.github.io/DeepStruggle](https://mihaild.github.io/DeepStruggle/). Stránka umí
načíst model ze souboru: přetáhni na ni `bot_latest.onnx`, zvol stranu (US nebo SSSR) a hraj.

## Co čekat

- Po prvních sezeních bot porazí náhodného hráče, ale ne moc víc. Silnější bude postupně, po
  týdnech tréninku.
- Kolik kroků tréninku sezení zvládne, uvidíš v logu (řádky `st/s` = kroků za sekundu) a ve
  `training_metrics.jsonl`. Autor trénoval silné boty 10 až 17 miliard kroků na RTX 4090.
- Sezení trénuje do celkového rozpočtu 4 miliardy kroků (`TOTAL_STEPS` ve skriptu), pak skončí samo.

## Když něco selže

Otevři verzi notebooku, záložku **Logs**, a pošli mi posledních pár desítek řádků. Nejčastější
příčiny: vypnutý internet, nezvolená karta T4 nebo neověřený telefon.
