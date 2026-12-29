// Optional settings import only. This class has no SQL write or arbitrary-query API.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Security.Cryptography;

[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

namespace OrcaProfiles
{
    public static class ReadOnlySqlite
    {
        private const string Lib = "winsqlite3.dll";
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int length, out IntPtr stmt, IntPtr tail);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_step(IntPtr stmt);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern IntPtr sqlite3_column_text(IntPtr stmt, int index);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_column_bytes(IntPtr stmt, int index);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_finalize(IntPtr stmt);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int sqlite3_close(IntPtr db);

        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        private static string Scalar(IntPtr db, string sql)
        {
            IntPtr stmt;
            if (sqlite3_prepare_v2(db, Utf8.GetBytes(sql + "\0"), -1, out stmt, IntPtr.Zero) != 0)
                throw new InvalidDataException("Unsupported Orca database layout.");
            try
            {
                int rc = sqlite3_step(stmt);
                if (rc == 101) return null;
                if (rc != 100) throw new InvalidDataException("Could not read the Orca database.");
                IntPtr value = sqlite3_column_text(stmt, 0);
                int count = sqlite3_column_bytes(stmt, 0);
                if (value == IntPtr.Zero || count < 0 || count > 8388608)
                    throw new InvalidDataException("Missing or oversized Orca document.");
                byte[] buffer = new byte[count];
                Marshal.Copy(value, buffer, 0, count);
                if (sqlite3_step(stmt) != 101) throw new InvalidDataException("Ambiguous Orca document.");
                return Utf8.GetString(buffer);
            }
            finally { sqlite3_finalize(stmt); }
        }

        public static string ReadDocument(string path, string profileId, string domain)
        {
            if (domain != "settings" && domain != "ui" && domain != "repos" && domain != "projectGroups")
                throw new ArgumentException("Unsupported Orca domain.");
            // The caller holds a deny-write handle and has rejected WAL/journal files.
            string uri = new Uri(Path.GetFullPath(path)).AbsoluteUri + "?mode=ro&immutable=1";
            IntPtr db;
            int rc = sqlite3_open_v2(Utf8.GetBytes(uri + "\0"), out db, 1 | 64, IntPtr.Zero);
            try
            {
                if (rc != 0) throw new IOException("Cannot open the offline Orca database read-only.");
                if (Scalar(db, "PRAGMA user_version") != "3" ||
                    Scalar(db, "SELECT value FROM profile_state_meta WHERE key='profile_id'") != profileId)
                    throw new InvalidDataException("Unexpected database version or profile ID.");
                string filter = " WHERE domain='" + domain + "'";
                if (Scalar(db, "SELECT 1 FROM profile_state_document_parts_meta" + filter) != null)
                    throw new InvalidDataException("Split documents cannot be safely imported.");
                string source = " FROM profile_state_documents" + filter + " AND domain_version=1";
                string json = Scalar(db, "SELECT payload" + source);
                if (json == null) throw new InvalidDataException("Missing or unsupported profile document.");
                using (var sha = SHA256.Create())
                {
                    string hash = BitConverter.ToString(sha.ComputeHash(Utf8.GetBytes(json))).Replace("-", "").ToLowerInvariant();
                    if (hash != Scalar(db, "SELECT content_hash" + source))
                        throw new InvalidDataException("Orca document checksum mismatch.");
                }
                return json;
            }
            finally { if (db != IntPtr.Zero) sqlite3_close(db); }
        }
    }
}
