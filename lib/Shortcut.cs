// Windows Shell's Unicode interface also works outside the current ANSI code page.
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace OrcaProfiles
{
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    internal class ShellLink { }

    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"),
        InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellLinkW
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size, IntPtr find, uint flags);
        void GetIDList(out IntPtr list);
        void SetIDList(IntPtr list);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder text, int size);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder args, int size);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string args);
        void GetHotkey(out short key);
        void SetHotkey(short key);
        void GetShowCmd(out int show);
        void SetShowCmd(int show);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder icon, int size, out int index);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string icon, int index);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
        void Resolve(IntPtr window, uint flags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path);
    }

    public static class Shortcut
    {
        public static string[] Read(string file)
        {
            var link = (IShellLinkW)new ShellLink();
            try
            {
                ((IPersistFile)link).Load(file, 0);
                var path = new StringBuilder(32768);
                var args = new StringBuilder(32768);
                link.GetPath(path, path.Capacity, IntPtr.Zero, 0);
                link.GetArguments(args, args.Capacity);
                return new string[] { path.ToString(), args.ToString() };
            }
            finally { Marshal.FinalReleaseComObject(link); }
        }

        public static void Create(string file, string exe, string args, string directory, string icon, string label)
        {
            string temp = Path.Combine(Path.GetDirectoryName(file), Guid.NewGuid().ToString("N") + ".lnk");
            try
            {
                var link = (IShellLinkW)new ShellLink();
                try
                {
                    link.SetPath(exe);
                    link.SetArguments(args);
                    link.SetWorkingDirectory(directory);
                    link.SetIconLocation(icon, 0);
                    link.SetDescription(label);
                    ((IPersistFile)link).Save(temp, true);
                }
                finally { Marshal.FinalReleaseComObject(link); }
                string[] saved = Read(temp);
                if (!String.Equals(saved[0], exe, StringComparison.OrdinalIgnoreCase) || saved[1] != args)
                    throw new IOException("Windows did not preserve the shortcut arguments.");
                File.Move(temp, file);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
