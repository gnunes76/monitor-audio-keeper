// IPolicyConfig is undocumented by Microsoft. It is the only known way to set the default output from code.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice
{
    void Activate();
    void OpenPropertyStore();
    void GetId([MarshalAs(UnmanagedType.LPWStr)] out string deviceId);
}

[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceCollection
{
    void GetCount(out uint deviceCount);
    void Item(uint deviceIndex, out IMMDevice device);
}

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator
{
    void EnumAudioEndpoints(int dataFlow, uint stateMask, out IMMDeviceCollection devices);
    void GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
}

[ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPolicyConfig
{
    void GetMixFormat();
    void GetDeviceFormat();
    void ResetDeviceFormat();
    void SetDeviceFormat();
    void GetProcessingPeriod();
    void SetProcessingPeriod();
    void GetShareMode();
    void SetShareMode();
    void GetPropertyValue();
    void SetPropertyValue();
    void SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string deviceId, int role);
}

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
class MMDeviceEnumeratorClass { }

[ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
class PolicyConfigClass { }

public static class AudioOutputs
{
    const int RenderFlow = 0;
    const uint ActiveState = 1;
    const int ConsoleRole = 0;
    const int MultimediaRole = 1;

    public static string[] GetActiveIds()
    {
        IMMDeviceEnumerator enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorClass();
        IMMDeviceCollection devices;
        enumerator.EnumAudioEndpoints(RenderFlow, ActiveState, out devices);
        uint deviceCount;
        devices.GetCount(out deviceCount);
        List<string> deviceIds = new List<string>();
        for (uint deviceIndex = 0; deviceIndex < deviceCount; deviceIndex++)
        {
            IMMDevice device;
            devices.Item(deviceIndex, out device);
            string deviceId;
            device.GetId(out deviceId);
            deviceIds.Add(deviceId);
        }
        return deviceIds.ToArray();
    }

    public static string GetSelectedId()
    {
        IMMDeviceEnumerator enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorClass();
        IMMDevice device;
        enumerator.GetDefaultAudioEndpoint(RenderFlow, MultimediaRole, out device);
        string deviceId;
        device.GetId(out deviceId);
        return deviceId;
    }

    public static void Select(string deviceId)
    {
        IPolicyConfig policyConfig = (IPolicyConfig)new PolicyConfigClass();
        policyConfig.SetDefaultEndpoint(deviceId, ConsoleRole);
        policyConfig.SetDefaultEndpoint(deviceId, MultimediaRole);
    }
}
