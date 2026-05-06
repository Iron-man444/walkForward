//+------------------------------------------------------------------+
//|                               Breakout_Strategy_EA_v8_Spread_WFA.mq5|
//|                                Copyright 2024, Gemini AI (Modified)|
//+------------------------------------------------------------------+
#property copyright "Gemini AI"
#property version   "1.41" 
#property strict

#include <Trade\Trade.mqh> 
#include <WalkForwardAnalysis2.mqh> // WFA Kütüphanesi Dahil Edildi

//--- GİRİŞ PARAMETRELERİ ---
input group "Money Management"
input double   FixLots         = 0.1;      // Sabit Lot
input double   RiskPercent     = 2.0;      // Risk Yüzdesi (0 = Sabit Lot)

input group "Trading Options"
input int      MaxOpenPositions= 3;        // Maksimum Eşzamanlı İşlem Sayısı
input bool     UseOCO          = false;    // OCO: İşlem açılınca diğer bekleyenleri sil

input group "Spread & Protection"
input int      MaxSpread_Points = 40;      // Maksimum Spread (Puan) - Bu değeri aşarsa emir iletmez
input int      MaxSL_Points     = 5000;    // Maksimum SL Puanı
input int      MaxChannel_Pts   = 8000;    // Kanal Tavan Puanı
input bool     UseChannelCap    = true;    // İşleme girmek için Max Kanal Genişliği

input group "Dynamic Channel Settings"
input int      BarsN            = 5;        // Kanal için bakılacak bar sayısı
input double   Entry_Multiplier = 0.1;      // Giriş Mesafesi (Kanal x 0.1)
input double   SL_Multiplier    = 1.0;      // Stop Loss Mesafesi (Kanal x 1.0)

input group "Dynamic Trailing Stop"
input double   TslTrigger_Mult  = 0.5;      // İzleyen Stop Tetikleme (Kanal x 0.5)
input double   TslStep_Mult     = 0.2;      // İzleyen Stop Adımı (Kanal x 0.2)

input group "Filters"
input bool     UseATRFilter     = true;     
input int      ATR_Period       = 14;       
input double   ATR_MinLevel     = 0.00020;  

input bool     UseADXFilter     = false;    
input int      ADX_Period       = 14;       
input double   ADX_MinLevel     = 25.0;     

input group "Trend Filters (EMA)"
input bool     UseEMAFilter      = false;   
input int      EMA_Period        = 50;
input bool     UseDoubleEMAFilter= false;   
input int      FastEMA_Period    = 20;
input int      SlowEMA_Period    = 50;

input group "Time Settings"
input bool     UseTimeFilter    = true;     
input int      CloseHour        = 22;       
input int      CloseMinute      = 55;       
input ENUM_TIMEFRAMES Timeframe = PERIOD_M5; 
input int      ExpirationHours  = 8;        

input group "System"
input long     Magic            = 93458762; 

//--- GLOBAL DEĞİŞKENLER ---
CTrade trade;
datetime lastBarTime = 0;
int handleATR, handleADX, handleEMA, handleFastEMA, handleSlowEMA;
double globalChannelRange = 0; 

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   // --- GENETİK OPTİMİZASYON HIZLANDIRICI (Geçersiz Parametreleri Eleme) ---
   if(MQLInfoInteger(MQL_OPTIMIZATION))
   {
      // Mantıksız parametre kombinasyonlarını reddet
      if(RiskPercent < 0 || RiskPercent > 20) return(INIT_PARAMETERS_INCORRECT); 
   }

   // WFA Başlatma Kontrolü
   if(!wfa_init()) 
   {
      Print("WFA başlatılamadı!");
      return(INIT_FAILED);
   }

   trade.SetExpertMagicNumber(Magic);
   
   if(UseATRFilter) handleATR = iATR(_Symbol, Timeframe, ATR_Period);
   if(UseADXFilter) handleADX = iADX(_Symbol, Timeframe, ADX_Period);
   if(UseEMAFilter) handleEMA = iMA(_Symbol, Timeframe, EMA_Period, 0, MODE_EMA, PRICE_CLOSE);
   if(UseDoubleEMAFilter) {
      handleFastEMA = iMA(_Symbol, Timeframe, FastEMA_Period, 0, MODE_EMA, PRICE_CLOSE);
      handleSlowEMA = iMA(_Symbol, Timeframe, SlowEMA_Period, 0, MODE_EMA, PRICE_CLOSE);
   }
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // WFA Zaman Kontrolü (Optimizasyon sınırları dışındaysa işlemleri durdurur)
   if(!wfa_ontick()) return;

   // Gün sonu kontrolü
   if(UseTimeFilter && IsEndOfDay()) { 
      if(PositionsTotal() > 0 || OrdersTotal() > 0) CloseAllPositionsAndOrders(); 
      return; 
   }

   // İzleyen Stop'u çalıştır
   ManageDynamicTrailingStop();

   // OCO Kontrolü: İsteğe bağlı olarak pozisyon varsa bekleyen emirleri sil
   if(UseOCO && CountOpenPositions() > 0 && OrdersTotal() > 0)
   {
      DeletePendingOrders(); 
   }

   // Yeni Mum Kontrolü
   if(IsNewBar())
   {
      // --- SPREAD KONTROLÜ ---
      if(!CheckSpread()) return;

      double highs[], lows[];
      ArraySetAsSeries(highs, true);
      ArraySetAsSeries(lows, true);
      
      if(CopyHigh(_Symbol, Timeframe, 1, BarsN, highs) == BarsN && CopyLow(_Symbol, Timeframe, 1, BarsN, lows) == BarsN) {
         globalChannelRange = highs[ArrayMaximum(highs)] - lows[ArrayMinimum(lows)];
      }
      
      if(MaxChannel_Pts > 0 && globalChannelRange > (MaxChannel_Pts * _Point)) 
         globalChannelRange = MaxChannel_Pts * _Point;

      // MAKSİMUM İŞLEM KONTROLÜ
      if(CountOpenPositions() >= MaxOpenPositions) return; 
      
      // Eski bekleyen emirleri yeni barda temizle (Kanal güncellendiği için)
      if(OrdersTotal() > 0) DeletePendingOrders(); 
      
      if(!CheckVolatilityFilters()) return;

      bool allowBuy = true;
      bool allowSell = true;
      CheckTrendFilters(allowBuy, allowSell);
      
      if(allowBuy || allowSell)
      {
         PlaceDynamicOrders(allowBuy, allowSell);
      }
   }
}

//+------------------------------------------------------------------+
//| Spread Kontrolü                                                  |
//+------------------------------------------------------------------+
bool CheckSpread()
{
   long currentSpread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(MaxSpread_Points > 0 && currentSpread > MaxSpread_Points) 
   {
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Dinamik Emir Yerleştirme                                         |
//+------------------------------------------------------------------+
void PlaceDynamicOrders(bool buyAllowed, bool sellAllowed)
{
   if(!CheckSpread()) return;

   double highs[], lows[];
   ArraySetAsSeries(highs, true);
   ArraySetAsSeries(lows, true);

   if(CopyHigh(_Symbol, Timeframe, 1, BarsN, highs) < BarsN || CopyLow(_Symbol, Timeframe, 1, BarsN, lows) < BarsN) return;

   double highestPrice = highs[ArrayMaximum(highs)];
   double lowestPrice  = lows[ArrayMinimum(lows)];
   double realChannelRange = highestPrice - lowestPrice;
   if(realChannelRange <= 0) return;

   double usedChannelRange = realChannelRange;
   double maxAllowedRange = MaxChannel_Pts * _Point;

   if(MaxChannel_Pts > 0 && realChannelRange > maxAllowedRange) 
   {
      if(UseChannelCap) usedChannelRange = maxAllowedRange;
      else return; 
   }

   double adjOrderDist = usedChannelRange * Entry_Multiplier;
   double adjSlDist    = usedChannelRange * SL_Multiplier;

   if(MaxSL_Points > 0 && adjSlDist > (MaxSL_Points * _Point)) adjSlDist = MaxSL_Points * _Point;

   double buyEntry = highestPrice + adjOrderDist;
   double sellEntry = lowestPrice - adjOrderDist;
   double buySL = buyEntry - adjSlDist;
   double sellSL = sellEntry + adjSlDist;

   int slPoints = (int)(adjSlDist / _Point);
   double lotToTrade = GetLotSize(slPoints);
   datetime expiration = TimeCurrent() + ExpirationHours * 3600;

   if(buyAllowed)
      trade.BuyStop(lotToTrade, NormalizeDouble(buyEntry, _Digits), _Symbol, NormalizeDouble(buySL, _Digits), 0.0, ORDER_TIME_SPECIFIED, expiration);
   
   if(sellAllowed)
      trade.SellStop(lotToTrade, NormalizeDouble(sellEntry, _Digits), _Symbol, NormalizeDouble(sellSL, _Digits), 0.0, ORDER_TIME_SPECIFIED, expiration);
}

//+------------------------------------------------------------------+
//| İzleyen Stop Yönetimi                                            |
//+------------------------------------------------------------------+
void ManageDynamicTrailingStop()
{
   if(globalChannelRange <= 0) {
      double h[], l[];
      ArraySetAsSeries(h, true); ArraySetAsSeries(l, true);
      if(CopyHigh(_Symbol, Timeframe, 1, BarsN, h) == BarsN && CopyLow(_Symbol, Timeframe, 1, BarsN, l) == BarsN)
         globalChannelRange = h[ArrayMaximum(h)] - l[ArrayMinimum(l)];
      else return;
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == Magic)
      {
         double sl = PositionGetDouble(POSITION_SL);
         double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         double currentPrice = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         
         double triggerDist = globalChannelRange * TslTrigger_Mult;
         double stepDist    = globalChannelRange * TslStep_Mult;
         double priceDiff   = MathAbs(currentPrice - openPrice);

         if(priceDiff > triggerDist)
         {
            if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY && currentPrice > openPrice)
            {
               double newSL = currentPrice - stepDist;
               if(newSL > sl + _Point || sl == 0) trade.PositionModify(ticket, NormalizeDouble(newSL, _Digits), 0.0);
            }
            else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL && currentPrice < openPrice)
            {
               double newSL = currentPrice + stepDist;
               if(newSL < sl - _Point || sl == 0) trade.PositionModify(ticket, NormalizeDouble(newSL, _Digits), 0.0);
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Bekleyen Emirleri Silme                                          |
//+------------------------------------------------------------------+
void DeletePendingOrders() 
{
   for(int i = OrdersTotal() - 1; i >= 0; i--) 
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket > 0 && OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == Magic) 
         trade.OrderDelete(ticket);
   }
}

//+------------------------------------------------------------------+
//| Lot Hesaplama                                                    |
//+------------------------------------------------------------------+
double GetLotSize(int inputSlPoints)
{
   if(RiskPercent <= 0 || inputSlPoints <= 0) return FixLots;
   double tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double margin = AccountInfoDouble(ACCOUNT_BALANCE) * (RiskPercent / 100.0);
   double lot = margin / (inputSlPoints * (tickVal <= 0 ? 1.0 : tickVal));
   
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   lot = MathFloor(lot / stepLot) * stepLot;
   return MathMin(maxLot, MathMax(minLot, lot));
}

//+------------------------------------------------------------------+
//| Filtreler ve Yardımcı Fonksiyonlar                               |
//+------------------------------------------------------------------+
bool CheckVolatilityFilters() {
   if(UseATRFilter && handleATR != INVALID_HANDLE) {
      double atr[]; if(CopyBuffer(handleATR, 0, 0, 1, atr) > 0 && atr[0] < ATR_MinLevel) return false;
   }
   if(UseADXFilter && handleADX != INVALID_HANDLE) {
      double adx[]; if(CopyBuffer(handleADX, 0, 0, 1, adx) > 0 && adx[0] < ADX_MinLevel) return false;
   }
   return true;
}

void CheckTrendFilters(bool &buy, bool &sell) {
   if(UseEMAFilter && handleEMA != INVALID_HANDLE) {
      double ema[], close[];
      if(CopyBuffer(handleEMA, 0, 1, 1, ema) > 0 && CopyClose(_Symbol, Timeframe, 1, 1, close) > 0) {
         if(close[0] > ema[0]) sell = false; else buy = false;
      }
   }
   if(UseDoubleEMAFilter && handleFastEMA != INVALID_HANDLE && handleSlowEMA != INVALID_HANDLE) {
      double fEma[], sEma[];
      if(CopyBuffer(handleFastEMA, 0, 1, 1, fEma) > 0 && CopyBuffer(handleSlowEMA, 0, 1, 1, sEma) > 0) {
         if(fEma[0] > sEma[0]) sell = false; else buy = false;
      }
   }
}

bool IsNewBar() {
   datetime currentBarTime = iTime(_Symbol, Timeframe, 0);
   if(lastBarTime != currentBarTime) { lastBarTime = currentBarTime; return true; }
   return false;
}

int CountOpenPositions() {
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      if(PositionGetTicket(i) > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == Magic) c++;
   }
   return c;
}

bool IsEndOfDay() {
   MqlDateTime dt; TimeCurrent(dt);
   return (dt.hour > CloseHour || (dt.hour == CloseHour && dt.min >= CloseMinute));
}

void CloseAllPositionsAndOrders() {
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == Magic) trade.PositionClose(t);
   }
   DeletePendingOrders();
}

//+------------------------------------------------------------------+
//| WFA Tester Fonksiyonları                                         |
//+------------------------------------------------------------------+
void OnTesterInit()
{
   wfa_testerinit();
}

double OnTester()
{
   wfa_ontester(); // Mevcut WFA fonksiyonu
   
   // --- GENETİK OPTİMİZASYON İÇİN ÖZEL SKOR (Custom Max) ---
   double profit    = TesterStatistics(STAT_PROFIT);
   double drawdown  = TesterStatistics(STAT_EQUITY_DD);
   double trades    = TesterStatistics(STAT_TRADES);
   double pf        = TesterStatistics(STAT_PROFIT_FACTOR);
   
   // 1. Kural: Yeterli işlem sayısına ulaşmayan kombinasyonları cezalandır
   if(trades < 5 ) return (-1.0); 
   
   // 2. Kural: Zarar eden sistemleri direkt ele
   if(profit <= 0) return (-1.0);
   
   // Sıfıra bölme hatasını engelle
   if(drawdown <= 0.0) drawdown = 0.01; 
   
   // 3. Kural: Kâr / Drawdown oranı (Recovery Factor benzeri) ile Profit Factor'ü harmanla
   double custom_score = (profit / drawdown) * pf;
   
   return (custom_score); 
}

void OnTesterDeinit()
{
   wfa_testerdeinit();
}
//+------------------------------------------------------------------+