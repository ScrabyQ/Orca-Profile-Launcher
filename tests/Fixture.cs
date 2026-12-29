// Tiny synthetic schema for the read-only importer. No existing database is accepted.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

public static class SyntheticOrcaDb
{
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern int sqlite3_open16([MarshalAs(UnmanagedType.LPWStr)] string name, out IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern int sqlite3_exec(IntPtr db, byte[] sql, IntPtr callback, IntPtr arg, IntPtr error);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern int sqlite3_close(IntPtr db);

    private static void Execute(IntPtr db, string sql)
    {
        if (sqlite3_exec(db, Encoding.UTF8.GetBytes(sql + "\0"), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) != 0)
            throw new Exception("Fixture creation failed.");
    }

    public static void Create(string file, string[] data, string fault)
    {
        using (File.Open(file, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
        IntPtr db;
        if (sqlite3_open16(file, out db) != 0) throw new Exception("Cannot initialize fixture.");
        try
        {
            Execute(db, "PRAGMA user_version=3;" +
                "CREATE TABLE profile_state_meta(key TEXT PRIMARY KEY, value TEXT);" +
                "INSERT INTO profile_state_meta VALUES ('profile_id','local-default');" +
                "CREATE TABLE profile_state_document_parts_meta(domain TEXT);" +
                "CREATE TABLE profile_state_documents(domain TEXT, domain_version INTEGER, payload TEXT, content_hash TEXT);");
            string[] names = { "settings", "ui", "repos", "projectGroups" };
            for (int i = 0; i < names.Length; i++)
            {
                string hash;
                using (var sha = SHA256.Create())
                    hash = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(data[i]))).Replace("-", "").ToLowerInvariant();
                Execute(db, "INSERT INTO profile_state_documents VALUES('" + names[i] + "',1,'" +
                    data[i].Replace("'", "''") + "','" + hash + "');");
            }
            if (fault == "hash") Execute(db, "UPDATE profile_state_documents SET content_hash='bad'");
            if (fault == "version") Execute(db, "PRAGMA user_version=4");
            if (fault == "parts") Execute(db, "INSERT INTO profile_state_document_parts_meta VALUES('settings')");
            if (fault == "id") Execute(db, "UPDATE profile_state_meta SET value='unrelated'");
        }
        finally { sqlite3_close(db); }
    }
}
