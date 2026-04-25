//+------------------------------------------------------------------+
//| Nasdaq_BullRun_Correction_Study.mq5                              |
//| Analyse bull runs / corrections sur NASDAQ via pivots %           |
//| Ne trade pas. Outil de recherche uniquement.                     |
//+------------------------------------------------------------------+
#property strict
#property script_show_inputs

input string          InpSymbol        = "";          // Vide = symbole du graphique
input ENUM_TIMEFRAMES InpTimeframe     = PERIOD_D1;   // D1 recommandé pour cycles majeurs
input int             InpBars          = 3000;        // Nombre de bougies à analyser
input double          InpReversalPct   = 7.0;         // Seuil pivot ZigZag en %
input double          InpMinBullPct    = 10.0;        // Bull run minimum retenu en %
input bool            InpUseHighLow    = false;       // false = close, true = high/low
input bool            InpExportCSV     = true;        // Export des résultats

struct Pivot
{
   int      index;
   datetime time;
   double   price;
   int      type; // -1 = low, +1 = high
};

struct Sample
{
   datetime bull_start_time;
   datetime bull_high_time;
   datetime correction_low_time;

   double bull_start_price;
   double bull_high_price;
   double correction_low_price;

   double bull_pct;
   double correction_pct;
   double retracement_ratio; // correction_pct / bull_pct
};

double BarHigh(MqlRates &r)
{
   if(InpUseHighLow)
      return r.high;
   return r.close;
}

double BarLow(MqlRates &r)
{
   if(InpUseHighLow)
      return r.low;
   return r.close;
}

void AddPivot(Pivot &pivots[], int &count, int index, datetime t, double price, int type)
{
   if(count > 0)
   {
      // Si même type que le dernier pivot, on garde le plus extrême
      if(pivots[count - 1].type == type)
      {
         if((type == 1 && price > pivots[count - 1].price) ||
            (type == -1 && price < pivots[count - 1].price))
         {
            pivots[count - 1].index = index;
            pivots[count - 1].time  = t;
            pivots[count - 1].price = price;
         }
         return;
      }

      // Évite doublon exact
      if(pivots[count - 1].index == index)
         return;
   }

   ArrayResize(pivots, count + 1);
   pivots[count].index = index;
   pivots[count].time  = t;
   pivots[count].price = price;
   pivots[count].type  = type;
   count++;
}

void BuildPivots(MqlRates &rates[], int n, double reversal_pct, Pivot &pivots[], int &pcount)
{
   ArrayResize(pivots, 0);
   pcount = 0;

   if(n < 10)
      return;

   double rev = reversal_pct / 100.0;

   int trend = 0; // 0 = indéfini, 1 = hausse, -1 = baisse

   double candidate_high = BarHigh(rates[0]);
   double candidate_low  = BarLow(rates[0]);
   int candidate_high_i  = 0;
   int candidate_low_i   = 0;

   for(int i = 1; i < n; i++)
   {
      double hi = BarHigh(rates[i]);
      double lo = BarLow(rates[i]);

      if(trend == 0)
      {
         if(hi > candidate_high)
         {
            candidate_high = hi;
            candidate_high_i = i;
         }

         if(lo < candidate_low)
         {
            candidate_low = lo;
            candidate_low_i = i;
         }

         if(hi >= candidate_low * (1.0 + rev))
         {
            AddPivot(pivots, pcount, candidate_low_i, rates[candidate_low_i].time, candidate_low, -1);
            trend = 1;
            candidate_high = hi;
            candidate_high_i = i;
         }
         else if(lo <= candidate_high * (1.0 - rev))
         {
            AddPivot(pivots, pcount, candidate_high_i, rates[candidate_high_i].time, candidate_high, 1);
            trend = -1;
            candidate_low = lo;
            candidate_low_i = i;
         }
      }
      else if(trend == 1)
      {
         if(hi > candidate_high)
         {
            candidate_high = hi;
            candidate_high_i = i;
         }

         if(lo <= candidate_high * (1.0 - rev))
         {
            AddPivot(pivots, pcount, candidate_high_i, rates[candidate_high_i].time, candidate_high, 1);
            trend = -1;
            candidate_low = lo;
            candidate_low_i = i;
         }
      }
      else if(trend == -1)
      {
         if(lo < candidate_low)
         {
            candidate_low = lo;
            candidate_low_i = i;
         }

         if(hi >= candidate_low * (1.0 + rev))
         {
            AddPivot(pivots, pcount, candidate_low_i, rates[candidate_low_i].time, candidate_low, -1);
            trend = 1;
            candidate_high = hi;
            candidate_high_i = i;
         }
      }
   }
}

int BuildSamples(Pivot &pivots[], int pcount, Sample &samples[])
{
   ArrayResize(samples, 0);
   int scount = 0;

   for(int i = 0; i < pcount - 2; i++)
   {
      if(pivots[i].type == -1 &&
         pivots[i + 1].type == 1 &&
         pivots[i + 2].type == -1)
      {
         double low_price  = pivots[i].price;
         double high_price = pivots[i + 1].price;
         double corr_low   = pivots[i + 2].price;

         if(low_price <= 0.0 || high_price <= 0.0)
            continue;

         double bull_pct = ((high_price / low_price) - 1.0) * 100.0;
         double correction_pct = (1.0 - (corr_low / high_price)) * 100.0;

         if(bull_pct < InpMinBullPct)
            continue;

         if(correction_pct <= 0.0)
            continue;

         ArrayResize(samples, scount + 1);

         samples[scount].bull_start_time       = pivots[i].time;
         samples[scount].bull_high_time        = pivots[i + 1].time;
         samples[scount].correction_low_time   = pivots[i + 2].time;

         samples[scount].bull_start_price      = low_price;
         samples[scount].bull_high_price       = high_price;
         samples[scount].correction_low_price  = corr_low;

         samples[scount].bull_pct              = bull_pct;
         samples[scount].correction_pct        = correction_pct;
         samples[scount].retracement_ratio     = correction_pct / bull_pct;

         scount++;
      }
   }

   return scount;
}

bool LinearRegression(Sample &samples[], int n, double &a, double &b, double &r2)
{
   if(n < 3)
      return false;

   double sum_x = 0.0;
   double sum_y = 0.0;
   double sum_xx = 0.0;
   double sum_xy = 0.0;

   for(int i = 0; i < n; i++)
   {
      double x = samples[i].bull_pct;
      double y = samples[i].correction_pct;

      sum_x  += x;
      sum_y  += y;
      sum_xx += x * x;
      sum_xy += x * y;
   }

   double denom = n * sum_xx - sum_x * sum_x;

   if(MathAbs(denom) < 0.0000001)
      return false;

   b = (n * sum_xy - sum_x * sum_y) / denom;
   a = (sum_y - b * sum_x) / n;

   double mean_y = sum_y / n;
   double ss_tot = 0.0;
   double ss_res = 0.0;

   for(int i = 0; i < n; i++)
   {
      double x = samples[i].bull_pct;
      double y = samples[i].correction_pct;
      double y_hat = a + b * x;

      ss_tot += MathPow(y - mean_y, 2.0);
      ss_res += MathPow(y - y_hat, 2.0);
   }

   if(ss_tot <= 0.0)
      r2 = 0.0;
   else
      r2 = 1.0 - ss_res / ss_tot;

   return true;
}

double Quantile(double &arr[], int n, double q)
{
   if(n <= 0)
      return 0.0;

   double tmp[];
   ArrayResize(tmp, n);

   for(int i = 0; i < n; i++)
      tmp[i] = arr[i];

   ArraySort(tmp);

   double pos = (n - 1) * q;
   int lo = (int)MathFloor(pos);
   int hi = (int)MathCeil(pos);

   if(lo == hi)
      return tmp[lo];

   double w = pos - lo;
   return tmp[lo] * (1.0 - w) + tmp[hi] * w;
}

void ExportSamplesCSV(string symbol, ENUM_TIMEFRAMES tf, Sample &samples[], int n)
{
   string filename = "BullRun_Correction_" + symbol + "_" + EnumToString(tf) + ".csv";

   int h = FileOpen(filename, FILE_WRITE | FILE_CSV | FILE_ANSI, ';');

   if(h == INVALID_HANDLE)
   {
      Print("Erreur FileOpen CSV : ", GetLastError());
      return;
   }

   FileWrite(h,
             "bull_start_time",
             "bull_high_time",
             "correction_low_time",
             "bull_start_price",
             "bull_high_price",
             "correction_low_price",
             "bull_pct",
             "correction_pct",
             "retracement_ratio_pct");

   for(int i = 0; i < n; i++)
   {
      FileWrite(h,
                TimeToString(samples[i].bull_start_time, TIME_DATE),
                TimeToString(samples[i].bull_high_time, TIME_DATE),
                TimeToString(samples[i].correction_low_time, TIME_DATE),
                DoubleToString(samples[i].bull_start_price, 2),
                DoubleToString(samples[i].bull_high_price, 2),
                DoubleToString(samples[i].correction_low_price, 2),
                DoubleToString(samples[i].bull_pct, 2),
                DoubleToString(samples[i].correction_pct, 2),
                DoubleToString(samples[i].retracement_ratio * 100.0, 2));
   }

   FileClose(h);

   Print("CSV exporté dans MQL5/Files/ : ", filename);
}

void OnStart()
{
   string symbol = InpSymbol;

   if(symbol == "")
      symbol = _Symbol;

   if(!SymbolSelect(symbol, true))
   {
      Print("Impossible de sélectionner le symbole : ", symbol);
      return;
   }

   MqlRates rates[];
   int copied = CopyRates(symbol, InpTimeframe, 0, InpBars, rates);

   if(copied < 200)
   {
      Print("Pas assez de données copiées. copied=", copied,
            ". Vérifie l'historique MT5 du symbole ", symbol);
      return;
   }

   ArraySetAsSeries(rates, false);

   Pivot pivots[];
   int pcount = 0;

   BuildPivots(rates, copied, InpReversalPct, pivots, pcount);

   if(pcount < 5)
   {
      Print("Pas assez de pivots détectés. Essaie de réduire InpReversalPct.");
      return;
   }

   Sample samples[];
   int scount = BuildSamples(pivots, pcount, samples);

   if(scount < 5)
   {
      Print("Pas assez d'échantillons bull run / correction. Essaie :");
      Print("- réduire InpMinBullPct");
      Print("- réduire InpReversalPct");
      Print("- augmenter InpBars");
      return;
   }

   double a = 0.0;
   double b = 0.0;
   double r2 = 0.0;

   if(!LinearRegression(samples, scount, a, b, r2))
   {
      Print("Régression impossible.");
      return;
   }

   double bull_arr[];
   double corr_arr[];
   double ratio_arr[];

   ArrayResize(bull_arr, scount);
   ArrayResize(corr_arr, scount);
   ArrayResize(ratio_arr, scount);

   double avg_bull = 0.0;
   double avg_corr = 0.0;
   double avg_ratio = 0.0;

   for(int i = 0; i < scount; i++)
   {
      bull_arr[i]  = samples[i].bull_pct;
      corr_arr[i]  = samples[i].correction_pct;
      ratio_arr[i] = samples[i].retracement_ratio;

      avg_bull  += samples[i].bull_pct;
      avg_corr  += samples[i].correction_pct;
      avg_ratio += samples[i].retracement_ratio;
   }

   avg_bull  /= scount;
   avg_corr  /= scount;
   avg_ratio /= scount;

   double q25_ratio = Quantile(ratio_arr, scount, 0.25);
   double q50_ratio = Quantile(ratio_arr, scount, 0.50);
   double q75_ratio = Quantile(ratio_arr, scount, 0.75);

   double q25_corr = Quantile(corr_arr, scount, 0.25);
   double q50_corr = Quantile(corr_arr, scount, 0.50);
   double q75_corr = Quantile(corr_arr, scount, 0.75);

   // Recherche du dernier pivot bas confirmé
   int last_low_pivot = -1;

   for(int i = pcount - 1; i >= 0; i--)
   {
      if(pivots[i].type == -1)
      {
         last_low_pivot = i;
         break;
      }
   }

   if(last_low_pivot < 0)
   {
      Print("Aucun pivot bas confirmé trouvé.");
      return;
   }

   int start_i = pivots[last_low_pivot].index;
   double start_price = pivots[last_low_pivot].price;
   datetime start_time = pivots[last_low_pivot].time;

   double current_high = start_price;
   datetime current_high_time = start_time;

   for(int i = start_i; i < copied; i++)
   {
      double hi = BarHigh(rates[i]);

      if(hi > current_high)
      {
         current_high = hi;
         current_high_time = rates[i].time;
      }
   }

   double current_close = rates[copied - 1].close;
   double current_bull_pct = ((current_high / start_price) - 1.0) * 100.0;

   double predicted_corr_pct = a + b * current_bull_pct;

   if(predicted_corr_pct < 0.0)
      predicted_corr_pct = 0.0;

   double regression_target = current_high * (1.0 - predicted_corr_pct / 100.0);

   double zone_q25_ratio = current_high * (1.0 - (current_bull_pct * q25_ratio) / 100.0);
   double zone_q50_ratio = current_high * (1.0 - (current_bull_pct * q50_ratio) / 100.0);
   double zone_q75_ratio = current_high * (1.0 - (current_bull_pct * q75_ratio) / 100.0);

   double zone_q25_corr = current_high * (1.0 - q25_corr / 100.0);
   double zone_q50_corr = current_high * (1.0 - q50_corr / 100.0);
   double zone_q75_corr = current_high * (1.0 - q75_corr / 100.0);

   Print("====================================================");
   Print(" NASDAQ BULL RUN / CORRECTION STUDY");
   Print(" Symbole : ", symbol);
   Print(" Timeframe : ", EnumToString(InpTimeframe));
   Print(" Bougies analysées : ", copied);
   Print(" Seuil pivot : ", DoubleToString(InpReversalPct, 2), "%");
   Print(" Bull run minimum : ", DoubleToString(InpMinBullPct, 2), "%");
   Print(" Pivots détectés : ", pcount);
   Print(" Échantillons valides : ", scount);
   Print("----------------------------------------------------");
   Print(" Régression : correction_pct = a + b * bull_pct");
   Print(" a = ", DoubleToString(a, 4));
   Print(" b = ", DoubleToString(b, 4));
   Print(" R2 = ", DoubleToString(r2, 4));
   Print("----------------------------------------------------");
   Print(" Moyenne bull run % : ", DoubleToString(avg_bull, 2), "%");
   Print(" Moyenne correction % : ", DoubleToString(avg_corr, 2), "%");
   Print(" Ratio correction/bull moyen : ", DoubleToString(avg_ratio * 100.0, 2), "%");
   Print(" Ratio correction/bull Q25 : ", DoubleToString(q25_ratio * 100.0, 2), "%");
   Print(" Ratio correction/bull médian : ", DoubleToString(q50_ratio * 100.0, 2), "%");
   Print(" Ratio correction/bull Q75 : ", DoubleToString(q75_ratio * 100.0, 2), "%");
   Print("----------------------------------------------------");
   Print(" Correction historique Q25 : ", DoubleToString(q25_corr, 2), "%");
   Print(" Correction historique médiane : ", DoubleToString(q50_corr, 2), "%");
   Print(" Correction historique Q75 : ", DoubleToString(q75_corr, 2), "%");
   Print("----------------------------------------------------");
   Print(" Bull run actuel estimé depuis le dernier pivot bas :");
   Print(" Départ : ", TimeToString(start_time, TIME_DATE), " @ ", DoubleToString(start_price, 2));
   Print(" Plus haut actuel : ", TimeToString(current_high_time, TIME_DATE), " @ ", DoubleToString(current_high, 2));
   Print(" Close actuel : ", DoubleToString(current_close, 2));
   Print(" Bull run actuel : ", DoubleToString(current_bull_pct, 2), "%");
   Print("----------------------------------------------------");
   Print(" Projection correction selon régression : ",
         DoubleToString(predicted_corr_pct, 2), "%");
   Print(" Niveau central régression : ",
         DoubleToString(regression_target, 2));
   Print("----------------------------------------------------");
   Print(" Zone par ratio correction/bull historique :");
   Print(" Q25 : ", DoubleToString(zone_q25_ratio, 2));
   Print(" Médiane : ", DoubleToString(zone_q50_ratio, 2));
   Print(" Q75 : ", DoubleToString(zone_q75_ratio, 2));
   Print("----------------------------------------------------");
   Print(" Zone par correction absolue historique :");
   Print(" Q25 : ", DoubleToString(zone_q25_corr, 2));
   Print(" Médiane : ", DoubleToString(zone_q50_corr, 2));
   Print(" Q75 : ", DoubleToString(zone_q75_corr, 2));
   Print("====================================================");

   if(pivots[pcount - 1].type == 1)
   {
      Print("Note : le dernier pivot confirmé est un sommet.");
      Print("Selon le seuil choisi, la correction peut déjà être en cours.");
   }
   else if(pivots[pcount - 1].type == -1)
   {
      Print("Note : le dernier pivot confirmé est un creux.");
      Print("Le bull run actuel est encore considéré comme en cours.");
   }

   if(r2 < 0.20)
   {
      Print("ATTENTION : R2 faible. La relation bull run % -> correction % est peu prédictive.");
   }

   if(InpExportCSV)
      ExportSamplesCSV(symbol, InpTimeframe, samples, scount);
}
