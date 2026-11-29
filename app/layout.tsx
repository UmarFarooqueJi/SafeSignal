export const metadata = {
  title: 'SafeSignal & HackIndia Suite',
  description: 'Production App Router and Express Backend Architecture',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
