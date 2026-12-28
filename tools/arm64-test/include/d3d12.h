// Wraps MinGW's d3d12.h. Its C macros for the two methods that return a
// descriptor handle take one argument; Blood's UI host uses the Windows SDK
// form, which passes the result as a second argument. The vtable slots match.
#pragma once
#include_next <d3d12.h>
#undef ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart
#undef ID3D12DescriptorHeap_GetGPUDescriptorHandleForHeapStart
#define ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(This, out) \
    ((This)->lpVtbl->GetCPUDescriptorHandleForHeapStart((This), (out)))
#define ID3D12DescriptorHeap_GetGPUDescriptorHandleForHeapStart(This, out) \
    ((This)->lpVtbl->GetGPUDescriptorHandleForHeapStart((This), (out)))
