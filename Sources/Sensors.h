// Датчики Apple Silicon: SMC (температуры, мощность, вентиляторы),
// HID (SSD, батарея) и IOReport (энергия и частоты). Права root не нужны.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define BL_MAX_FANS 4

typedef struct {
    float cpuTemp, cpuTempMax, gpuTemp, gpuTempMax;  // °C, 0 = нет данных
    float systemWatts;                               // 0 = нет данных
    int fanCount;
    float fanRPM[BL_MAX_FANS];
} BLSmc;

typedef struct {
    bool valid;
    float cpuWatts, gpuWatts, aneWatts, dramWatts;
    float effMHz, perfMHz, gpuMHz;  // средняя частота в активном состоянии, 0 = простой, -1 = неизвестно
} BLPower;

void bl_open(void);
void bl_read_smc(BLSmc *out, bool full);
void bl_read_hid(float *ssd, float *battery);
void bl_power_reset(void);          // новая точка отсчёта
void bl_read_power(BLPower *out);   // среднее с прошлого вызова
