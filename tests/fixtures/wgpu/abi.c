/**
 * @file
 * @brief Prints the C layouts that the wgpu bindings depend on.
 *
 * The wgpu header layout probe: a test-only program that prints, as JSON,
 * the size, alignment and field offsets of every wgpu-native structure the
 * runtime lays out for itself (nupp.runtime.provider.wgpumemory).
 * .github/scripts/test-wgpu-conformance.mjs compiles it against the exact
 * headers of the pinned release, and wgpu-conformance.nupp then holds each of
 * the runtime's layouts to what these headers say. The output is one object
 * keyed by the runtime's name for each layout:
 *
 *   {
 *   "WGPUStringView":{"size":16,"alignment":8,"fields":{"data":0,"length":8}},
 *   ...
 *   }
 *
 * A layout lists the fields the runtime declares, which need not be all of
 * the C structure's.
 */

#include "wgpu.h"

#include <stddef.h>
#include <stdio.h>

/* Opens the entry for layout N, measured from C type T, through the opening
 * brace of its fields. The entry is closed by printing "}}". */
#define TYPE(N, T)                                                             \
  printf("\"" #N "\":{\"size\":%zu,\"alignment\":%zu,\"fields\":{", sizeof(T), \
         _Alignof(T))

/* One field's offset; fields are separated by the caller's commas. */
#define FIELD(T, F) printf("\"" #F "\":%zu", offsetof(T, F))

static void renderlayouts (void) {
  TYPE(WGPUExtent3D, WGPUExtent3D);
  FIELD(WGPUExtent3D, width);
  putchar(',');
  FIELD(WGPUExtent3D, height);
  putchar(',');
  FIELD(WGPUExtent3D, depthOrArrayLayers);
  puts("}},");

  TYPE(WGPUOrigin3D, WGPUOrigin3D);
  FIELD(WGPUOrigin3D, x);
  putchar(',');
  FIELD(WGPUOrigin3D, y);
  putchar(',');
  FIELD(WGPUOrigin3D, z);
  puts("}},");

  TYPE(WGPUTexelCopyBufferLayout, WGPUTexelCopyBufferLayout);
  FIELD(WGPUTexelCopyBufferLayout, offset);
  putchar(',');
  FIELD(WGPUTexelCopyBufferLayout, bytesPerRow);
  putchar(',');
  FIELD(WGPUTexelCopyBufferLayout, rowsPerImage);
  puts("}},");

  TYPE(WGPUTexelCopyTextureInfo, WGPUTexelCopyTextureInfo);
  FIELD(WGPUTexelCopyTextureInfo, texture);
  putchar(',');
  FIELD(WGPUTexelCopyTextureInfo, mipLevel);
  putchar(',');
  FIELD(WGPUTexelCopyTextureInfo, origin);
  putchar(',');
  FIELD(WGPUTexelCopyTextureInfo, aspect);
  puts("}},");

  TYPE(WGPUTexelCopyBufferInfo, WGPUTexelCopyBufferInfo);
  FIELD(WGPUTexelCopyBufferInfo, layout);
  putchar(',');
  FIELD(WGPUTexelCopyBufferInfo, buffer);
  puts("}},");

  TYPE(WGPUTextureDescriptor, WGPUTextureDescriptor);
  FIELD(WGPUTextureDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUTextureDescriptor, label);
  putchar(',');
  FIELD(WGPUTextureDescriptor, usage);
  putchar(',');
  FIELD(WGPUTextureDescriptor, dimension);
  putchar(',');
  FIELD(WGPUTextureDescriptor, size);
  putchar(',');
  FIELD(WGPUTextureDescriptor, format);
  putchar(',');
  FIELD(WGPUTextureDescriptor, mipLevelCount);
  putchar(',');
  FIELD(WGPUTextureDescriptor, sampleCount);
  putchar(',');
  FIELD(WGPUTextureDescriptor, viewFormatCount);
  putchar(',');
  FIELD(WGPUTextureDescriptor, viewFormats);
  puts("}},");

  TYPE(WGPUTextureViewDescriptor, WGPUTextureViewDescriptor);
  FIELD(WGPUTextureViewDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, label);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, format);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, dimension);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, baseMipLevel);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, mipLevelCount);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, baseArrayLayer);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, arrayLayerCount);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, aspect);
  putchar(',');
  FIELD(WGPUTextureViewDescriptor, usage);
  puts("}},");

  TYPE(WGPUSamplerDescriptor, WGPUSamplerDescriptor);
  FIELD(WGPUSamplerDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, label);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, addressModeU);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, addressModeV);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, addressModeW);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, magFilter);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, minFilter);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, mipmapFilter);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, lodMinClamp);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, lodMaxClamp);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, compare);
  putchar(',');
  FIELD(WGPUSamplerDescriptor, maxAnisotropy);
  puts("}},");

  TYPE(WGPUBlendComponent, WGPUBlendComponent);
  FIELD(WGPUBlendComponent, operation);
  putchar(',');
  FIELD(WGPUBlendComponent, srcFactor);
  putchar(',');
  FIELD(WGPUBlendComponent, dstFactor);
  puts("}},");

  TYPE(WGPUBlendState, WGPUBlendState);
  FIELD(WGPUBlendState, color);
  putchar(',');
  FIELD(WGPUBlendState, alpha);
  puts("}},");

  TYPE(WGPUColor, WGPUColor);
  FIELD(WGPUColor, r);
  putchar(',');
  FIELD(WGPUColor, g);
  putchar(',');
  FIELD(WGPUColor, b);
  putchar(',');
  FIELD(WGPUColor, a);
  puts("}},");

  TYPE(WGPUColorTargetState, WGPUColorTargetState);
  FIELD(WGPUColorTargetState, nextInChain);
  putchar(',');
  FIELD(WGPUColorTargetState, format);
  putchar(',');
  FIELD(WGPUColorTargetState, blend);
  putchar(',');
  FIELD(WGPUColorTargetState, writeMask);
  puts("}},");

  TYPE(WGPUMultisampleState, WGPUMultisampleState);
  FIELD(WGPUMultisampleState, nextInChain);
  putchar(',');
  FIELD(WGPUMultisampleState, count);
  putchar(',');
  FIELD(WGPUMultisampleState, mask);
  putchar(',');
  FIELD(WGPUMultisampleState, alphaToCoverageEnabled);
  puts("}},");

  TYPE(WGPUPrimitiveState, WGPUPrimitiveState);
  FIELD(WGPUPrimitiveState, nextInChain);
  putchar(',');
  FIELD(WGPUPrimitiveState, topology);
  putchar(',');
  FIELD(WGPUPrimitiveState, stripIndexFormat);
  putchar(',');
  FIELD(WGPUPrimitiveState, frontFace);
  putchar(',');
  FIELD(WGPUPrimitiveState, cullMode);
  putchar(',');
  FIELD(WGPUPrimitiveState, unclippedDepth);
  puts("}},");

  TYPE(WGPUStencilFaceState, WGPUStencilFaceState);
  FIELD(WGPUStencilFaceState, compare);
  putchar(',');
  FIELD(WGPUStencilFaceState, failOp);
  putchar(',');
  FIELD(WGPUStencilFaceState, depthFailOp);
  putchar(',');
  FIELD(WGPUStencilFaceState, passOp);
  puts("}},");

  TYPE(WGPUDepthStencilState, WGPUDepthStencilState);
  FIELD(WGPUDepthStencilState, nextInChain);
  putchar(',');
  FIELD(WGPUDepthStencilState, format);
  putchar(',');
  FIELD(WGPUDepthStencilState, depthWriteEnabled);
  putchar(',');
  FIELD(WGPUDepthStencilState, depthCompare);
  putchar(',');
  FIELD(WGPUDepthStencilState, stencilFront);
  putchar(',');
  FIELD(WGPUDepthStencilState, stencilBack);
  putchar(',');
  FIELD(WGPUDepthStencilState, stencilReadMask);
  putchar(',');
  FIELD(WGPUDepthStencilState, stencilWriteMask);
  putchar(',');
  FIELD(WGPUDepthStencilState, depthBias);
  putchar(',');
  FIELD(WGPUDepthStencilState, depthBiasSlopeScale);
  putchar(',');
  FIELD(WGPUDepthStencilState, depthBiasClamp);
  puts("}},");

  TYPE(WGPUVertexAttribute, WGPUVertexAttribute);
  FIELD(WGPUVertexAttribute, nextInChain);
  putchar(',');
  FIELD(WGPUVertexAttribute, format);
  putchar(',');
  FIELD(WGPUVertexAttribute, offset);
  putchar(',');
  FIELD(WGPUVertexAttribute, shaderLocation);
  puts("}},");

  TYPE(WGPUVertexBufferLayout, WGPUVertexBufferLayout);
  FIELD(WGPUVertexBufferLayout, nextInChain);
  putchar(',');
  FIELD(WGPUVertexBufferLayout, stepMode);
  putchar(',');
  FIELD(WGPUVertexBufferLayout, arrayStride);
  putchar(',');
  FIELD(WGPUVertexBufferLayout, attributeCount);
  putchar(',');
  FIELD(WGPUVertexBufferLayout, attributes);
  puts("}},");

  TYPE(WGPUVertexState, WGPUVertexState);
  FIELD(WGPUVertexState, nextInChain);
  putchar(',');
  FIELD(WGPUVertexState, module);
  putchar(',');
  FIELD(WGPUVertexState, entryPoint);
  putchar(',');
  FIELD(WGPUVertexState, constantCount);
  putchar(',');
  FIELD(WGPUVertexState, constants);
  putchar(',');
  FIELD(WGPUVertexState, bufferCount);
  putchar(',');
  FIELD(WGPUVertexState, buffers);
  puts("}},");

  TYPE(WGPUFragmentState, WGPUFragmentState);
  FIELD(WGPUFragmentState, nextInChain);
  putchar(',');
  FIELD(WGPUFragmentState, module);
  putchar(',');
  FIELD(WGPUFragmentState, entryPoint);
  putchar(',');
  FIELD(WGPUFragmentState, constantCount);
  putchar(',');
  FIELD(WGPUFragmentState, constants);
  putchar(',');
  FIELD(WGPUFragmentState, targetCount);
  putchar(',');
  FIELD(WGPUFragmentState, targets);
  puts("}},");

  TYPE(WGPURenderPipelineDescriptor, WGPURenderPipelineDescriptor);
  FIELD(WGPURenderPipelineDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, label);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, layout);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, vertex);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, primitive);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, depthStencil);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, multisample);
  putchar(',');
  FIELD(WGPURenderPipelineDescriptor, fragment);
  puts("}},");

  TYPE(WGPURenderPassColorAttachment, WGPURenderPassColorAttachment);
  FIELD(WGPURenderPassColorAttachment, nextInChain);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, view);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, depthSlice);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, resolveTarget);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, loadOp);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, storeOp);
  putchar(',');
  FIELD(WGPURenderPassColorAttachment, clearValue);
  puts("}},");

  TYPE(WGPURenderPassDepthStencilAttachment,
       WGPURenderPassDepthStencilAttachment);
  FIELD(WGPURenderPassDepthStencilAttachment, nextInChain);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, view);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, depthLoadOp);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, depthStoreOp);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, depthClearValue);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, depthReadOnly);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, stencilLoadOp);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, stencilStoreOp);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, stencilClearValue);
  putchar(',');
  FIELD(WGPURenderPassDepthStencilAttachment, stencilReadOnly);
  puts("}},");

  TYPE(WGPURenderPassDescriptor, WGPURenderPassDescriptor);
  FIELD(WGPURenderPassDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, label);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, colorAttachmentCount);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, colorAttachments);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, depthStencilAttachment);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, occlusionQuerySet);
  putchar(',');
  FIELD(WGPURenderPassDescriptor, timestampWrites);
  puts("}},");
}

int main (void) {
  puts("{");
  TYPE(WGPUNativeDisplayHandle, WGPUNativeDisplayHandle);
  FIELD(WGPUNativeDisplayHandle, type);
  putchar(',');

  /* The handle data is a union of platform handles, which the runtime
   * declares as two plain words starting at this offset. */
  printf("\"words\":%zu", offsetof(WGPUNativeDisplayHandle, data));
  puts("}},");

  TYPE(WGPUStringView, WGPUStringView);
  FIELD(WGPUStringView, data);
  putchar(',');
  FIELD(WGPUStringView, length);
  puts("}},");

  TYPE(WGPUChainedStruct, WGPUChainedStruct);
  FIELD(WGPUChainedStruct, next);
  putchar(',');
  FIELD(WGPUChainedStruct, sType);
  puts("}},");

  TYPE(WGPUFuture, WGPUFuture);
  FIELD(WGPUFuture, id);
  puts("}},");

  /* The callback-info structures that carry a mode share one layout, which
   * the runtime declares once as WGPUCallbackInfo. */
  TYPE(WGPUCallbackInfo, WGPURequestAdapterCallbackInfo);
  FIELD(WGPURequestAdapterCallbackInfo, nextInChain);
  putchar(',');
  FIELD(WGPURequestAdapterCallbackInfo, mode);
  putchar(',');
  FIELD(WGPURequestAdapterCallbackInfo, callback);
  putchar(',');
  FIELD(WGPURequestAdapterCallbackInfo, userdata1);
  putchar(',');
  FIELD(WGPURequestAdapterCallbackInfo, userdata2);
  puts("}},");

  TYPE(WGPUUncapturedErrorCallbackInfo, WGPUUncapturedErrorCallbackInfo);
  FIELD(WGPUUncapturedErrorCallbackInfo, nextInChain);
  putchar(',');
  FIELD(WGPUUncapturedErrorCallbackInfo, callback);
  putchar(',');
  FIELD(WGPUUncapturedErrorCallbackInfo, userdata1);
  putchar(',');
  FIELD(WGPUUncapturedErrorCallbackInfo, userdata2);
  puts("}},");

  TYPE(WGPUInstanceExtras, WGPUInstanceExtras);
  FIELD(WGPUInstanceExtras, chain);
  putchar(',');
  FIELD(WGPUInstanceExtras, backends);
  putchar(',');
  FIELD(WGPUInstanceExtras, flags);
  putchar(',');
  FIELD(WGPUInstanceExtras, dx12ShaderCompiler);
  putchar(',');
  FIELD(WGPUInstanceExtras, gles3MinorVersion);
  putchar(',');
  FIELD(WGPUInstanceExtras, glFenceBehaviour);
  putchar(',');
  FIELD(WGPUInstanceExtras, dxcPath);
  putchar(',');
  FIELD(WGPUInstanceExtras, dxcMaxShaderModel);
  putchar(',');
  FIELD(WGPUInstanceExtras, dx12PresentationSystem);
  putchar(',');
  FIELD(WGPUInstanceExtras, budgetForDeviceCreation);
  putchar(',');
  FIELD(WGPUInstanceExtras, budgetForDeviceLoss);
  putchar(',');
  FIELD(WGPUInstanceExtras, displayHandle);
  puts("}},");

  TYPE(WGPUInstanceDescriptor, WGPUInstanceDescriptor);
  FIELD(WGPUInstanceDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUInstanceDescriptor, requiredFeatureCount);
  putchar(',');
  FIELD(WGPUInstanceDescriptor, requiredFeatures);
  putchar(',');
  FIELD(WGPUInstanceDescriptor, requiredLimits);
  puts("}},");

  TYPE(WGPURequestAdapterOptions, WGPURequestAdapterOptions);
  FIELD(WGPURequestAdapterOptions, nextInChain);
  putchar(',');
  FIELD(WGPURequestAdapterOptions, featureLevel);
  putchar(',');
  FIELD(WGPURequestAdapterOptions, powerPreference);
  putchar(',');
  FIELD(WGPURequestAdapterOptions, forceFallbackAdapter);
  putchar(',');
  FIELD(WGPURequestAdapterOptions, backendType);
  putchar(',');
  FIELD(WGPURequestAdapterOptions, compatibleSurface);
  puts("}},");

  TYPE(WGPUAdapterInfo, WGPUAdapterInfo);
  FIELD(WGPUAdapterInfo, nextInChain);
  putchar(',');
  FIELD(WGPUAdapterInfo, vendor);
  putchar(',');
  FIELD(WGPUAdapterInfo, architecture);
  putchar(',');
  FIELD(WGPUAdapterInfo, device);
  putchar(',');
  FIELD(WGPUAdapterInfo, description);
  putchar(',');
  FIELD(WGPUAdapterInfo, backendType);
  putchar(',');
  FIELD(WGPUAdapterInfo, adapterType);
  putchar(',');
  FIELD(WGPUAdapterInfo, vendorID);
  putchar(',');
  FIELD(WGPUAdapterInfo, deviceID);
  putchar(',');
  FIELD(WGPUAdapterInfo, subgroupMinSize);
  putchar(',');
  FIELD(WGPUAdapterInfo, subgroupMaxSize);
  puts("}},");

  TYPE(WGPULimits, WGPULimits);
  FIELD(WGPULimits, nextInChain);
  putchar(',');
  FIELD(WGPULimits, maxTextureDimension1D);
  putchar(',');
  FIELD(WGPULimits, maxTextureDimension2D);
  putchar(',');
  FIELD(WGPULimits, maxTextureDimension3D);
  putchar(',');
  FIELD(WGPULimits, maxTextureArrayLayers);
  putchar(',');
  FIELD(WGPULimits, maxBindGroups);
  putchar(',');
  FIELD(WGPULimits, maxBindGroupsPlusVertexBuffers);
  putchar(',');
  FIELD(WGPULimits, maxBindingsPerBindGroup);
  putchar(',');
  FIELD(WGPULimits, maxDynamicUniformBuffersPerPipelineLayout);
  putchar(',');
  FIELD(WGPULimits, maxDynamicStorageBuffersPerPipelineLayout);
  putchar(',');
  FIELD(WGPULimits, maxSampledTexturesPerShaderStage);
  putchar(',');
  FIELD(WGPULimits, maxSamplersPerShaderStage);
  putchar(',');
  FIELD(WGPULimits, maxStorageBuffersPerShaderStage);
  putchar(',');
  FIELD(WGPULimits, maxStorageTexturesPerShaderStage);
  putchar(',');
  FIELD(WGPULimits, maxUniformBuffersPerShaderStage);
  putchar(',');
  FIELD(WGPULimits, maxUniformBufferBindingSize);
  putchar(',');
  FIELD(WGPULimits, maxStorageBufferBindingSize);
  putchar(',');
  FIELD(WGPULimits, minUniformBufferOffsetAlignment);
  putchar(',');
  FIELD(WGPULimits, minStorageBufferOffsetAlignment);
  putchar(',');
  FIELD(WGPULimits, maxVertexBuffers);
  putchar(',');
  FIELD(WGPULimits, maxBufferSize);
  putchar(',');
  FIELD(WGPULimits, maxVertexAttributes);
  putchar(',');
  FIELD(WGPULimits, maxVertexBufferArrayStride);
  putchar(',');
  FIELD(WGPULimits, maxInterStageShaderVariables);
  putchar(',');
  FIELD(WGPULimits, maxColorAttachments);
  putchar(',');
  FIELD(WGPULimits, maxColorAttachmentBytesPerSample);
  putchar(',');
  FIELD(WGPULimits, maxComputeWorkgroupStorageSize);
  putchar(',');
  FIELD(WGPULimits, maxComputeInvocationsPerWorkgroup);
  putchar(',');
  FIELD(WGPULimits, maxComputeWorkgroupSizeX);
  putchar(',');
  FIELD(WGPULimits, maxComputeWorkgroupSizeY);
  putchar(',');
  FIELD(WGPULimits, maxComputeWorkgroupSizeZ);
  putchar(',');
  FIELD(WGPULimits, maxComputeWorkgroupsPerDimension);
  putchar(',');
  FIELD(WGPULimits, maxImmediateSize);
  puts("}},");

  TYPE(WGPUQueueDescriptor, WGPUQueueDescriptor);
  FIELD(WGPUQueueDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUQueueDescriptor, label);
  puts("}},");

  TYPE(WGPUDeviceDescriptor, WGPUDeviceDescriptor);
  FIELD(WGPUDeviceDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, label);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, requiredFeatureCount);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, requiredFeatures);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, requiredLimits);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, defaultQueue);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, deviceLostCallbackInfo);
  putchar(',');
  FIELD(WGPUDeviceDescriptor, uncapturedErrorCallbackInfo);
  puts("}},");

  TYPE(WGPUBufferDescriptor, WGPUBufferDescriptor);
  FIELD(WGPUBufferDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUBufferDescriptor, label);
  putchar(',');
  FIELD(WGPUBufferDescriptor, usage);
  putchar(',');
  FIELD(WGPUBufferDescriptor, size);
  putchar(',');
  FIELD(WGPUBufferDescriptor, mappedAtCreation);
  puts("}},");

  TYPE(WGPUBufferBindingLayout, WGPUBufferBindingLayout);
  FIELD(WGPUBufferBindingLayout, nextInChain);
  putchar(',');
  FIELD(WGPUBufferBindingLayout, type);
  putchar(',');
  FIELD(WGPUBufferBindingLayout, hasDynamicOffset);
  putchar(',');
  FIELD(WGPUBufferBindingLayout, minBindingSize);
  puts("}},");

  TYPE(WGPUSamplerBindingLayout, WGPUSamplerBindingLayout);
  FIELD(WGPUSamplerBindingLayout, nextInChain);
  putchar(',');
  FIELD(WGPUSamplerBindingLayout, type);
  puts("}},");

  TYPE(WGPUTextureBindingLayout, WGPUTextureBindingLayout);
  FIELD(WGPUTextureBindingLayout, nextInChain);
  putchar(',');
  FIELD(WGPUTextureBindingLayout, sampleType);
  putchar(',');
  FIELD(WGPUTextureBindingLayout, viewDimension);
  putchar(',');
  FIELD(WGPUTextureBindingLayout, multisampled);
  puts("}},");

  TYPE(WGPUStorageTextureBindingLayout, WGPUStorageTextureBindingLayout);
  FIELD(WGPUStorageTextureBindingLayout, nextInChain);
  putchar(',');
  FIELD(WGPUStorageTextureBindingLayout, access);
  putchar(',');
  FIELD(WGPUStorageTextureBindingLayout, format);
  putchar(',');
  FIELD(WGPUStorageTextureBindingLayout, viewDimension);
  puts("}},");

  TYPE(WGPUBindGroupLayoutEntry, WGPUBindGroupLayoutEntry);
  FIELD(WGPUBindGroupLayoutEntry, nextInChain);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, binding);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, visibility);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, bindingArraySize);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, buffer);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, sampler);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, texture);
  putchar(',');
  FIELD(WGPUBindGroupLayoutEntry, storageTexture);
  puts("}},");

  TYPE(WGPUBindGroupLayoutDescriptor, WGPUBindGroupLayoutDescriptor);
  FIELD(WGPUBindGroupLayoutDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUBindGroupLayoutDescriptor, label);
  putchar(',');
  FIELD(WGPUBindGroupLayoutDescriptor, entryCount);
  putchar(',');
  FIELD(WGPUBindGroupLayoutDescriptor, entries);
  puts("}},");

  TYPE(WGPUPipelineLayoutDescriptor, WGPUPipelineLayoutDescriptor);
  FIELD(WGPUPipelineLayoutDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUPipelineLayoutDescriptor, label);
  putchar(',');
  FIELD(WGPUPipelineLayoutDescriptor, bindGroupLayoutCount);
  putchar(',');
  FIELD(WGPUPipelineLayoutDescriptor, bindGroupLayouts);
  putchar(',');
  FIELD(WGPUPipelineLayoutDescriptor, immediateSize);
  puts("}},");

  TYPE(WGPUShaderSourceSPIRV, WGPUShaderSourceSPIRV);
  FIELD(WGPUShaderSourceSPIRV, chain);
  putchar(',');
  FIELD(WGPUShaderSourceSPIRV, codeSize);
  putchar(',');
  FIELD(WGPUShaderSourceSPIRV, code);
  puts("}},");

  TYPE(WGPUShaderSourceWGSL, WGPUShaderSourceWGSL);
  FIELD(WGPUShaderSourceWGSL, chain);
  putchar(',');
  FIELD(WGPUShaderSourceWGSL, code);
  puts("}},");

  TYPE(WGPUShaderModuleDescriptor, WGPUShaderModuleDescriptor);
  FIELD(WGPUShaderModuleDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUShaderModuleDescriptor, label);
  puts("}},");

  TYPE(WGPUComputeState, WGPUComputeState);
  FIELD(WGPUComputeState, nextInChain);
  putchar(',');
  FIELD(WGPUComputeState, module);
  putchar(',');
  FIELD(WGPUComputeState, entryPoint);
  putchar(',');
  FIELD(WGPUComputeState, constantCount);
  putchar(',');
  FIELD(WGPUComputeState, constants);
  puts("}},");

  TYPE(WGPUComputePipelineDescriptor, WGPUComputePipelineDescriptor);
  FIELD(WGPUComputePipelineDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUComputePipelineDescriptor, label);
  putchar(',');
  FIELD(WGPUComputePipelineDescriptor, layout);
  putchar(',');
  FIELD(WGPUComputePipelineDescriptor, compute);
  puts("}},");

  TYPE(WGPUBindGroupEntry, WGPUBindGroupEntry);
  FIELD(WGPUBindGroupEntry, nextInChain);
  putchar(',');
  FIELD(WGPUBindGroupEntry, binding);
  putchar(',');
  FIELD(WGPUBindGroupEntry, buffer);
  putchar(',');
  FIELD(WGPUBindGroupEntry, offset);
  putchar(',');
  FIELD(WGPUBindGroupEntry, size);
  putchar(',');
  FIELD(WGPUBindGroupEntry, sampler);
  putchar(',');
  FIELD(WGPUBindGroupEntry, textureView);
  puts("}},");

  TYPE(WGPUBindGroupDescriptor, WGPUBindGroupDescriptor);
  FIELD(WGPUBindGroupDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUBindGroupDescriptor, label);
  putchar(',');
  FIELD(WGPUBindGroupDescriptor, layout);
  putchar(',');
  FIELD(WGPUBindGroupDescriptor, entryCount);
  putchar(',');
  FIELD(WGPUBindGroupDescriptor, entries);
  puts("}},");

  TYPE(WGPUCommandEncoderDescriptor, WGPUCommandEncoderDescriptor);
  FIELD(WGPUCommandEncoderDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUCommandEncoderDescriptor, label);
  puts("}},");

  TYPE(WGPUCommandBufferDescriptor, WGPUCommandBufferDescriptor);
  FIELD(WGPUCommandBufferDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUCommandBufferDescriptor, label);
  puts("}},");

  TYPE(WGPUPassTimestampWrites, WGPUPassTimestampWrites);
  FIELD(WGPUPassTimestampWrites, nextInChain);
  putchar(',');
  FIELD(WGPUPassTimestampWrites, querySet);
  putchar(',');
  FIELD(WGPUPassTimestampWrites, beginningOfPassWriteIndex);
  putchar(',');
  FIELD(WGPUPassTimestampWrites, endOfPassWriteIndex);
  puts("}},");

  TYPE(WGPUComputePassDescriptor, WGPUComputePassDescriptor);
  FIELD(WGPUComputePassDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUComputePassDescriptor, label);
  putchar(',');
  FIELD(WGPUComputePassDescriptor, timestampWrites);
  puts("}},");

  renderlayouts();

  TYPE(WGPUQuerySetDescriptor, WGPUQuerySetDescriptor);
  FIELD(WGPUQuerySetDescriptor, nextInChain);
  putchar(',');
  FIELD(WGPUQuerySetDescriptor, label);
  putchar(',');
  FIELD(WGPUQuerySetDescriptor, type);
  putchar(',');
  FIELD(WGPUQuerySetDescriptor, count);
  puts("}}");
  puts("}");

  return 0;
}
